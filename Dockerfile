FROM alpine:3.20 AS builder
ARG TARGETPLATFORM

RUN apk add --no-cache \
    build-base \
    git \
    linux-headers \
    pkgconfig

RUN case "$TARGETPLATFORM" in \
      "linux/arm/v7") \
        ;; \
      *) \
        apk add --no-cache nftables-dev libmnl-dev \
        ;; \
    esac

WORKDIR /build

# 1. Сборка awg-proxy
RUN git clone --depth 1 https://github.com/timbrs/amneziawg-mikrotik-c.git awg && \
    make -C /build/awg

# 2. Сборка демона под целевую платформу
WORKDIR /build/dnsmap
RUN case "$TARGETPLATFORM" in \
      "linux/arm/v7") \
        git clone --depth 1 https://github.com/postmdk/dnsmap-iptables.git . \
        ;; \
      *) \
        git clone --depth 1 https://github.com/postmdk/dnsmap.git . \
        ;; \
    esac && \
    make

# Финальный образ
FROM alpine:3.20
ARG TARGETPLATFORM

RUN apk add --no-cache \
#    wireguard-tools-wg-quick \
    wireguard-tools \
    iproute2 \
    libstdc++ \
    libgcc && \
#    ca-certificates \
#    tzdata && \
    case "$TARGETPLATFORM" in \
      "linux/arm/v7") \
        apk add --no-cache iptables iptables-legacy \
        ;; \
      *) \
        apk add --no-cache nftables \
        ;; \
    esac

COPY --from=builder /build/builds/awg-proxy /usr/local/bin/awg-proxy
COPY --from=builder /build/dnsmap/bin/dnsmap /usr/local/bin/dnsmap
COPY entrypoint.sh /entrypoint.sh

RUN chmod +x /usr/local/bin/awg-proxy /usr/local/bin/dnsmap /entrypoint.sh

ENTRYPOINT ["/entrypoint.sh"]
