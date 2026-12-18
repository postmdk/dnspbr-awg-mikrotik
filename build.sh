#!/bin/bash

#docker buildx build --no-cache --platform linux/arm64 -t postmdk/awg-dnspbr:arm64 --load .
#docker buildx build --no-cache --platform linux/arm/v7 -t postmdk/awg-dnspbr:arm --load .
docker buildx build --no-cache --push --platform linux/arm,linux/arm64,linux/amd64 -t postmdk/awg-dnspbr:latest .
