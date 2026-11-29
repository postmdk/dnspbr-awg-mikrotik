FROM alpine:3.20 AS builder

RUN apk add --no-cache \
    build-base \
    git \
    linux-headers \
    pkgconfig \
    ldns-dev \
    nftables-dev \
    libmnl-dev

WORKDIR /build

# 1. Сборка awg-proxy
RUN git clone --depth 1 https://github.com/timbrs/amneziawg-mikrotik-c.git awg && \
    make -C /build/awg

# 2. Сборка dnspbr из исходников
RUN git clone --depth 1 https://github.com/postmdk/dnsmap.git dnsmap
WORKDIR /build/dnsmap
RUN make

# Финальный образ
FROM alpine:3.20

RUN apk add --no-cache \
    wireguard-tools-wg-quick \
    iproute2 \
    nftables \
    ldns \
    libstdc++ \
    libgcc \
    ca-certificates \
    tzdata

COPY --from=builder /build/builds/awg-proxy /usr/local/bin/awg-proxy
COPY --from=builder /build/dnsmap/bin/dnsmap /usr/local/bin/dnsmap
COPY entrypoint.sh /entrypoint.sh

RUN chmod +x /usr/local/bin/awg-proxy /usr/local/bin/dnsmap /entrypoint.sh

ENTRYPOINT ["/entrypoint.sh"]
