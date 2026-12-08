FROM golang:latest AS builder
# Build stage with latest Go version

LABEL org.opencontainers.image.source https://github.com/clyecao/ip-derper

# Set environment variables for build
ENV CGO_ENABLED=0 \
    GOOS=linux

WORKDIR /app

# Clone the latest tailscale repository

# Only for China mainland users: Use mirror to download
# RUN go env -w GO111MODULE=on && \
#     go env -w GOPROXY=https://goproxy.cn,direct

# Only for China mainland users: Use mirror to download
# RUN git clone --depth 1 --branch main https://gh.llkk.cc/https://github.com/tailscale/tailscale.git

RUN git clone --depth 1 --branch main https://github.com/tailscale/tailscale.git && \
    cd tailscale/cmd/derper && \
    go build -buildvcs=false -ldflags "-s -w" -o /app/derper

# Runtime stage with minimal Alpine image
FROM alpine:latest

WORKDIR /app

# ========= CONFIG =========
# - derper args
ENV DERP_HOST=127.0.0.1
ENV DERP_STUN true
ENV DERP_VERIFY_CLIENTS false
ENV DERP_SELF_CERT true
# ==========================

# Install only necessary packages

# Only for China mainland users: Use mirror to download
# RUN sed -i 's#https\?://dl-cdn.alpinelinux.org/alpine#https://mirrors.aliyun.com/alpine#g' /etc/apk/repositories

# Prepare certs directory
RUN apk --no-cache add openssl \
    && rm -rf /var/cache/apk/* && \
    mkdir -p /app/certs && \
    chmod 700 /app/certs

# Copy necessary files
COPY build_cert.sh /app/
COPY --from=builder /app/derper /app/derper

# Set executable permissions
RUN chmod +x /app/derper /app/build_cert.sh

# Build self-signed certs && start derper with enhanced security
CMD if [ "${DERP_SELF_CERT}" = "true" ]; then \
        /app/build_cert.sh $DERP_HOST /app/certs /app/san.conf; \
    fi && \
    /app/derper --hostname=$DERP_HOST \
    --certmode=manual \
    --certdir=/app/certs \
    --stun=$DERP_STUN \
    --verify-clients=$DERP_VERIFY_CLIENTS
