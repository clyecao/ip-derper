# syntax=docker/dockerfile:1

FROM golang:1.27-trixie AS builder

LABEL org.opencontainers.image.source="https://github.com/clyecao/ip-derper"

# An empty TAILSCALE_REF resolves to the newest release tag at build time.
ARG TAILSCALE_REPO=https://github.com/tailscale/tailscale.git
ARG TAILSCALE_REF=
ARG TAILSCALE_COMMIT=

ENV CGO_ENABLED=0 \
    GOOS=linux \
    GOTOOLCHAIN=local \
    GOFLAGS=-mod=readonly \
    GOPROXY=https://proxy.golang.org,direct

WORKDIR /src

RUN set -e; \
    git init -q .; \
    git remote add origin "$TAILSCALE_REPO"; \
    if [ -z "${TAILSCALE_REF}" ]; then \
        TAILSCALE_REF=$(git ls-remote --refs --tags "$TAILSCALE_REPO" 'v1.*' \
                        | cut -f2 | sed 's#refs/tags/##' \
                        | grep -Ev -- '-' | sort -V | tail -n1); \
        test -n "$TAILSCALE_REF"; \
        echo "Resolved Tailscale release: $TAILSCALE_REF"; \
    fi; \
    { git fetch -q --depth 1 origin "refs/tags/$TAILSCALE_REF" \
      || git fetch -q --depth 1 origin "$TAILSCALE_REF"; }; \
    git checkout -q "$(git rev-parse 'FETCH_HEAD^{commit}')"; \
    if [ -n "$TAILSCALE_COMMIT" ]; then \
        test "$(git rev-parse HEAD)" = "$TAILSCALE_COMMIT" \
          || { echo "ERROR: $TAILSCALE_REF moved to $(git rev-parse HEAD), expected $TAILSCALE_COMMIT" >&2; exit 1; }; \
    fi; \
    cd cmd/derper; \
    go build -trimpath -buildvcs=false -ldflags "-s -w" -o /out/derper; \
    go version > /out/go-version; \
    git -C /src rev-parse HEAD > /out/tailscale-commit

FROM alpine:3.25

ARG TAILSCALE_REF=

LABEL org.opencontainers.image.source="https://github.com/clyecao/ip-derper" \
      org.opencontainers.image.licenses="Apache-2.0" \
      com.ip-derper.tailscale-ref="${TAILSCALE_REF}"

WORKDIR /app

ENV DERP_HOST=127.0.0.1 \
    DERP_STUN=true \
    DERP_VERIFY_CLIENTS=false \
    DERP_SELF_CERT=true \
    DERP_CERTMODE=manual \
    DERP_ACME_IP_CERTS=false \
    DERP_CERT_REUSE=false

RUN apk add --no-cache openssl \
    && mkdir -p /app/certs \
    && chmod 700 /app/certs

COPY --chmod=0755 build_cert.sh /app/build_cert.sh
COPY --from=builder --chmod=0755 /out/derper /app/derper
COPY --from=builder /out/go-version /out/tailscale-commit /app/

EXPOSE 443/tcp
EXPOSE 3478/udp

# TCP probe only: with --verify-clients, "/" answers 502 and would look unhealthy.
HEALTHCHECK --interval=30s --timeout=5s --start-period=15s --retries=3 \
    CMD nc -z -w 3 127.0.0.1 443 || exit 1

# exec makes derper PID 1 so SIGTERM on stop is handled.
CMD set -e; \
    if [ "${DERP_SELF_CERT}" = "true" ] && [ "${DERP_CERTMODE}" = "manual" ]; then \
        /app/build_cert.sh "$DERP_HOST" /app/certs /app/san.conf; \
    fi; \
    set -- --hostname="$DERP_HOST" \
        --certmode="$DERP_CERTMODE" \
        --certdir=/app/certs \
        --stun="$DERP_STUN" \
        --verify-clients="$DERP_VERIFY_CLIENTS"; \
    if [ "${DERP_ACME_IP_CERTS}" = "true" ]; then \
        set -- "$@" --acme-ip-certs; \
    fi; \
    exec /app/derper "$@"
