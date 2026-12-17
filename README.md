Multi-architecture container image for MikroTik RouterOS that runs `awg-proxy` alongside a local WireGuard interface (`wg0`), routes container and transit traffic through the tunnel, and runs `dnsmap` for DNS-based transparent redirection.

## Supported Architectures

Published as a single multi-arch manifest (`linux/arm/v7`, `linux/arm64`, `linux/amd64`) with architecture-aware build and firewall selection:

* **`linux/arm/v7` (`armv7l`, e.g. MikroTik hAP ac²):** built with `dnsmap-iptables` and uses `iptables-legacy` (`nat` table `MASQUERADE` and `DNSMAP`).
* **`linux/arm64` and `linux/amd64` (e.g. MikroTik hAP ax3, x86_64 Supported only on Mikrotik ROS >= 7.21):** built with `dnsmap` and uses `nftables` (`table inet awg_nat` with `masquerade` on `wg0`).

```text
  LAN Client
    |-- (1) DNS Query (:53) ------------+
    |-- (2) Traffic -> 10.64.0.0/15 -+  |
    |-- (3) Other traffic to awg  +  |  |
                                  |  |  |
+---------------------------------|--|--|-----------------------------------+
| Container: postmdk/awg-dnspbr   v  v  v                                   |
|                                                                           |
|   +--------------------+         +------------------------------------+   |
|   |       dnsmap       |-------->| NAT & Firewall (auto-detected)     |   |
|   | Fake-IP + Upstream |         |  * arm/v7:      iptables-legacy    |   |
|   +--------------------+         |  * arm64/amd64: nftables           |   |
|                                  +------------------+-----------------+   |
|                                                     |                     |
|   +--------------------+         +------------------v-----------------+   |
|   |     awg-proxy      |<--------|        WireGuard (wg0)             |   |
|   | (127.0.0.1:51820)  |         |  default route + MASQUERADE        |   |
|   +---------+----------+         +------------------------------------+   |
|             |                                                             |
+-------------|-------------------------------------------------------------+
              | UDP (bypass route via eth0 gateway)
              v
      [ Remote AWG Server ]


Environment Variables
Required:

AWG_CLIENT_PRIV — client AmneziaWG private key
AWG_CLIENT_PUB — client AmneziaWG public key
AWG_SERVER_PUB — server AmneziaWG public key
AWG_REMOTE — remote AmneziaWG/proxy endpoint (ip:port or [ipv6]:port)
AWG_JC
AWG_MIN
AWG_MAX
AWG_H1
AWG_H2
AWG_H3
AWG_H4
AWG_S1
AWG_S2
...
```
see https://github.com/timbrs/amneziawg-mikrotik-c
```text

Tunnel & Interface:
AWG_ADDR (default: 10.7.1.6/24 in entrypoint-arm64.sh, 10.7.1.5/24 in entrypoint-armV7.sh) — address assigned to wg0

AWG_PSK (optional) — AmneziaWG preshared key
AWG_MTU (default: 1420) — MTU for wg0
AWG_LOCAL_PORT (default: 51820) — local UDP port on 127.0.0.1 for awg-proxy
AWG_PARAMS (optional) — extra CLI arguments passed to awg-proxy

DNS & Redirection (dnsmap):

DNSPBR_LISTEN (default: 0.0.0.0) — DNS listen address
DNSPBR_PORT (default: 53) — DNS listen port
DNSPBR_UPSTREAM (default: 9.9.9.10) — upstream DNS resolver
DNSPBR_RANGE (default: 10.64.0.0/15) — fake-IP pool range

Routing:

DOCKER_INTERFACE (default: eth0) — container interface for policy routing (needed in last virsion ROS, as name veth intarface name e. g. veth-dnspbr)
DOCKER_ROUTE_TABLE (default: 101) — routing table ID for incoming traffic on DOCKER_INTERFACE
```
```text
1. In RouterOS (/container/envs), create an environment list with the required AWG_* variables and any overrides (AWG_ADDR, AWG_PSK, AWG_PARAMS, DNSPBR_*, etc.).
2. In RouterOS DNS (/ip/dns/static), forward required target domains (type=FWD) to the container IP address    so dnsmap resolves them into the fake-IP pool (10.64.0.0/15 by default).
3. In RouterOS routes (/ip/route), add a route for 10.64.0.0/15 (or your DNSPBR_RANGE) with gateway=<container_ip> so traffic to fake-IPs enters the container and exits through wg0.
```
```text
All transit traffic arriving at the container is routed through wg0 such as fake-IP connections to 10.64.0.0/15 except the underlying proxy transport to AWG_REMOTE.
```

see https://github.com/postmdk/dnsmap
