#!/bin/sh
set -eu

AWG_ADDR="${AWG_ADDR:-10.7.1.6/24}"
AWG_CLIENT_PRIV="${AWG_CLIENT_PRIV:?AWG_CLIENT_PRIV is required}"
AWG_CLIENT_PUB="${AWG_CLIENT_PUB:?AWG_CLIENT_PUB is required}"
AWG_SERVER_PUB="${AWG_SERVER_PUB:?AWG_SERVER_PUB is required}"
AWG_PSK="${AWG_PSK:-}"
AWG_MTU="${AWG_MTU:-1420}"

AWG_REMOTE="${AWG_REMOTE:?AWG_REMOTE (ip:port) is required}"
AWG_LOCAL_PORT="${AWG_LOCAL_PORT:-51820}"
AWG_PARAMS="${AWG_PARAMS:-}"

DNSPBR_LISTEN="${DNSPBR_LISTEN:-0.0.0.0}"
DNSPBR_PORT="${DNSPBR_PORT:-53}"
DNSPBR_UPSTREAM="${DNSPBR_UPSTREAM:-9.9.9.10}"
DNSPBR_RANGE="${DNSPBR_RANGE:-10.64.0.0/15}"

DOCKER_INTERFACE="${DOCKER_INTERFACE:-eth0}"
DOCKER_ROUTE_TABLE="${DOCKER_ROUTE_TABLE:-101}"

ARCH="$(uname -m)"
AWG_PID=""
DNSMAP_PID=""
AWG_REMOTE_HOST=""
CLEANED=0

fw_setup() {
    case "${ARCH}" in
        armv7l)
            if ! iptables-legacy -w -t nat -C POSTROUTING -o wg0 -j MASQUERADE 2>/dev/null; then
                iptables-legacy -w -t nat -A POSTROUTING -o wg0 -j MASQUERADE
            fi
            ;;
        aarch64|x86_64)
            nft delete table inet awg_nat 2>/dev/null || true
            nft -f - <<EOF
table inet awg_nat {
    chain postrouting {
        type nat hook postrouting priority srcnat; policy accept;
        oifname "wg0" masquerade
    }
}
EOF
            ;;
        *)
            echo "ERROR: unsupported architecture: ${ARCH}" >&2
            exit 1
            ;;
    esac
}

fw_cleanup() {
    case "${ARCH}" in
        armv7l)
            iptables-legacy -w -t nat -D POSTROUTING -o wg0 -j MASQUERADE 2>/dev/null || true
            ;;
        aarch64|x86_64)
            nft delete table inet awg_nat 2>/dev/null || true
            ;;
    esac
}

cleanup() {
    [ "${CLEANED}" -eq 1 ] && return 0
    CLEANED=1

    echo "Stopping services..."
    [ -n "${DNSMAP_PID}" ] && kill "${DNSMAP_PID}" 2>/dev/null || true
    [ -n "${AWG_PID}" ] && kill "${AWG_PID}" 2>/dev/null || true
    wait "${DNSMAP_PID}" 2>/dev/null || true
    wait "${AWG_PID}" 2>/dev/null || true

    fw_cleanup

    ip rule del iif "${DOCKER_INTERFACE}" lookup "${DOCKER_ROUTE_TABLE}" 2>/dev/null || true
    ip -6 rule del iif "${DOCKER_INTERFACE}" lookup "${DOCKER_ROUTE_TABLE}" 2>/dev/null || true

    if [ -n "${AWG_REMOTE_HOST}" ]; then
        case "${AWG_REMOTE_HOST}" in
            *:*) ip -6 route del "${AWG_REMOTE_HOST}/128" 2>/dev/null || true ;;
            *)   ip route del "${AWG_REMOTE_HOST}/32" 2>/dev/null || true ;;
        esac
    fi

    ip link del wg0 2>/dev/null || true
}

on_signal() {
    cleanup
    exit 0
}
trap on_signal TERM INT

# 1. AmneziaWG proxy
# shellcheck disable=SC2086
/usr/local/bin/awg-proxy \
    -l "127.0.0.1:${AWG_LOCAL_PORT}" \
    -r "${AWG_REMOTE}" \
    ${AWG_PARAMS} &
AWG_PID=$!

# 2. WireGuard interface
ip link del wg0 2>/dev/null || true
ip link add wg0 type wireguard
ip address add "${AWG_ADDR}" dev wg0
ip link set mtu "${AWG_MTU}" up dev wg0

WG_CONF="/tmp/wg0.conf"
umask 077
cat > "${WG_CONF}" <<EOF
[Interface]
PrivateKey = ${AWG_CLIENT_PRIV}

[Peer]
PublicKey = ${AWG_SERVER_PUB}
Endpoint = 127.0.0.1:${AWG_LOCAL_PORT}
AllowedIPs = 0.0.0.0/0, ::/0
PersistentKeepalive = 25
EOF

if [ -n "${AWG_PSK}" ]; then
    printf "PresharedKey = %s\n" "${AWG_PSK}" >> "${WG_CONF}"
fi

wg setconf wg0 "${WG_CONF}"
rm -f "${WG_CONF}"

# 3. Маршрут до endpoint в обход wg0
case "${AWG_REMOTE}" in
    \[*\]:*)
        AWG_REMOTE_HOST="${AWG_REMOTE#\[}"
        AWG_REMOTE_HOST="${AWG_REMOTE_HOST%%\]*}"
        ;;
    *)
        AWG_REMOTE_HOST="${AWG_REMOTE%:*}"
        ;;
esac

ENDPOINT_ROUTE="$(ip route get "${AWG_REMOTE_HOST}" 2>/dev/null | head -n 1 || true)"
ENDPOINT_GW=""
ENDPOINT_DEV=""

set -- ${ENDPOINT_ROUTE}
while [ "$#" -gt 0 ]; do
    case "$1" in
        via)
            ENDPOINT_GW="$2"
            shift 2
            ;;
        dev)
            ENDPOINT_DEV="$2"
            shift 2
            ;;
        *)
            shift
            ;;
    esac
done

if [ -z "${ENDPOINT_DEV}" ]; then
    echo "ERROR: cannot determine route to AWG_REMOTE=${AWG_REMOTE_HOST}" >&2
    cleanup
    exit 1
fi

case "${AWG_REMOTE_HOST}" in
    *:*)
        if [ -n "${ENDPOINT_GW}" ]; then
            ip -6 route replace "${AWG_REMOTE_HOST}/128" via "${ENDPOINT_GW}" dev "${ENDPOINT_DEV}"
        else
            ip -6 route replace "${AWG_REMOTE_HOST}/128" dev "${ENDPOINT_DEV}"
        fi
        ;;
    *)
        if [ -n "${ENDPOINT_GW}" ]; then
            ip route replace "${AWG_REMOTE_HOST}/32" via "${ENDPOINT_GW}" dev "${ENDPOINT_DEV}"
        else
            ip route replace "${AWG_REMOTE_HOST}/32" dev "${ENDPOINT_DEV}"
        fi
        ;;
esac

# 4. Маршрутизация через wg0 и таблица PBR
ip route replace default dev wg0
ip -6 route replace default dev wg0 2>/dev/null || true

ip route replace default dev wg0 table "${DOCKER_ROUTE_TABLE}"
ip -6 route replace default dev wg0 table "${DOCKER_ROUTE_TABLE}" 2>/dev/null || true

ip rule del iif "${DOCKER_INTERFACE}" lookup "${DOCKER_ROUTE_TABLE}" 2>/dev/null || true
ip rule add iif "${DOCKER_INTERFACE}" lookup "${DOCKER_ROUTE_TABLE}" pref 300

ip -6 rule del iif "${DOCKER_INTERFACE}" lookup "${DOCKER_ROUTE_TABLE}" 2>/dev/null || true
ip -6 rule add iif "${DOCKER_INTERFACE}" lookup "${DOCKER_ROUTE_TABLE}" pref 300 2>/dev/null || true

# 5. NAT под архитектуру
fw_setup

# 6. dnsmap
/usr/local/bin/dnsmap \
    -a "${DNSPBR_LISTEN}" \
    -p "${DNSPBR_PORT}" \
    -u "${DNSPBR_UPSTREAM}" \
    -r "${DNSPBR_RANGE}" &
DNSMAP_PID=$!

# 7. Контроль обоих демонов
while kill -0 "${AWG_PID}" 2>/dev/null && kill -0 "${DNSMAP_PID}" 2>/dev/null; do
    sleep 2
done

echo "ERROR: background service exited (awg-proxy or dnsmap)" >&2
cleanup
exit 1
