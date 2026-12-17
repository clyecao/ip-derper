[简体中文](README.zh-CN.md)

# Tailscale IP Derper

A [Tailscale](https://github.com/tailscale/tailscale) DERP server for Linux and Docker, using self-signed certificates for servers without domains.

<p align="center">
  <a href="https://github.com/clyecao/ip-derper/actions/workflows/docker-publish.yml"><img src="https://github.com/clyecao/ip-derper/actions/workflows/docker-publish.yml/badge.svg" alt="Docker"></a>
  <img src="https://img.shields.io/github/license/clyecao/ip-derper" alt="GitHub License">
</p>


## Features

- Builds from the newest Tailscale **release** at build time (not the `main` development branch), rebuilt monthly
- Base image patch releases are picked up automatically
- Automatic self-signed certificate generation, or use your own / Let's Encrypt IP certificates
- Images are signed with cosign (keyless) and carry SBOM + SLSA provenance attestations

## Prerequisites

- Linux with systemd for native deployment, or Docker / Podman for containers
- Or **Go 1.27.5+** (or **Go 1.26.12+** on the 1.26 branch) for manual compilation

> **Security note:** Go 1.27.3 / 1.26.10 were the first releases that distrust the compromised eMudhra intermediate CAs ([CVE-2026-111943](https://pkg.go.dev/vuln/GO-2026-6809), [TS-2026-013](https://tailscale.com/security-bulletins)). The mitigation is compiled into the binary, so after upgrading the Go toolchain you must **recompile** derper — upgrading the toolchain alone leaves already-built binaries exposed. Current releases are Go 1.27.5 / 1.26.12, and this image is rebuilt monthly from the newest release, so it picks up such fixes without manual intervention.

## Installation

### Linux binary deployment (no Docker required)

Use this on an Ubuntu or Debian VPS with systemd. [Releases](https://github.com/clyecao/ip-derper/releases) include amd64 (x86_64) and arm64 (aarch64) binaries. Run these commands in an empty directory on the VPS to download and verify the pinned release. The host needs curl, tar and coreutils.

```bash
version=v0.2.0
arch=$(dpkg --print-architecture)
bundle="ip-derper-linux-$arch"
base="https://github.com/clyecao/ip-derper/releases/download/$version"
curl -fLO "$base/$bundle.tar.gz" && curl -fLO "$base/SHA256SUMS" &&
  sha256sum --check --ignore-missing SHA256SUMS &&
  tar -xzf "$bundle.tar.gz" &&
  sudo install -m 0755 "$bundle/ip-derper" /usr/local/bin/ip-derper &&
  sudo install -m 0644 "$bundle/ip-derper@.service" /etc/systemd/system/ &&
  sudo systemctl daemon-reload
```

Run `tailscale status` to confirm the VPS has joined your tailnet. By default the service verifies clients through the local tailscaled daemon. Replace the example address with the **public IPv4 address** of the VPS and allow TCP 443 and UDP 3478. Stop the old Docker container first if it owns those ports.

```bash
DERP_IP=203.0.113.10
sudo systemctl enable --now "ip-derper@$DERP_IP.service"
sudo journalctl -u "ip-derper@$DERP_IP.service" -n 30 --no-pager
```

On first start, derper generates a self-signed certificate. The JSON in the journal includes the node’s `HostName` and `CertName: sha256-raw:…`. Add this node to a region in the existing policy’s `derpMap.Regions` using the [Tailscale custom DERP guide](https://tailscale.com/kb/1118/custom-derp-servers). Run `tailscale netcheck` on another client to check relay latency. The certificate and node key persist under `/var/lib/ip-derper-<public IPv4>/` across restarts. If migrating from a Docker deployment with a self-signed certificate, update the policy with the new fingerprint.

To upgrade, repeat the download and installation steps for the new release, then run `sudo systemctl restart "ip-derper@$DERP_IP.service"`. To stop and disable the service, run `sudo systemctl disable --now "ip-derper@$DERP_IP.service"`. On a build machine, run `packaging/build-release.sh ./dist` with Go 1.27.5 to build the release archives.

### Use with Docker / Podman (Recommended)

```bash
# Pull the latest image
docker pull ghcr.io/clyecao/ip-derper:latest

# Run the container
docker run -d --name ip-derper -p 443:443 -p 3478:3478/udp ghcr.io/clyecao/ip-derper:latest
```

### Use with Docker Compose / Podman Compose
An example `docker-compose.yml` file should look like this:

```yaml
services:
  derper:
    image: ghcr.io/clyecao/ip-derper:latest
    container_name: derper # Or your favorite
    restart: unless-stopped
    ports:
      - "443:443" # DERP server port
      - "3478:3478/udp" # STUN port
    environment:
      - DERP_HOST=127.0.0.1 # Change this to your server's public internet IP
      - DERP_VERIFY_CLIENTS=false # If you don't want other clients to use this DERP, add your server to your Tailnet and set it to true
```

## Certificates

A DERP server reachable by IP needs *some* certificate. There are three options, in order of preference.

### 1. Let's Encrypt IP certificates (best, needs port 80)

Since [Let's Encrypt issues IP address certificates](https://letsencrypt.org/2025/07/01/issuing-our-first-ip-address-certificate), derper can obtain and renew them automatically. Certificates are short-lived (~6 days) and renewed on demand.

```yaml
    ports:
      - "443:443"
      - "80:80"      # required for the ACME HTTP-01 challenge
      - "3478:3478/udp"
    environment:
      - DERP_HOST=203.0.113.10
      - DERP_SELF_CERT=false
      - DERP_CERTMODE=letsencrypt
      - DERP_ACME_IP_CERTS=true
```

The ACME server must be able to reach port 80 on that IP. Because the certificate chains to a public CA, **you do not need to set `certName` in your derpmap** — there is nothing to update when it renews.

### 2. Self-signed, rotated on every start (default)

The container generates a fresh ECDSA P-384 certificate on startup, valid for 365 days, and never reuses it. The private key only ever lives inside that container's writable layer.

Because the certificate changes, the `certName` in your derpmap changes too. The fingerprint is printed at startup in a greppable form:

```bash
docker logs ip-derper 2>&1 | grep derp-cert-name
# derp-cert-name=sha256-raw:82dd15e5...
```

Put that value into the `certName` field of your DERP node, then restart the Tailscale clients (or wait for the derpmap to propagate). Forgetting this step is the most common reason a custom DERP node "silently stops working" after a container restart.

### 3. Self-signed, reused across restarts

If you would rather pin the fingerprint once, set `DERP_CERT_REUSE=true` and keep `/app/certs` on a volume:

```yaml
    environment:
      - DERP_CERT_REUSE=true
    volumes:
      - ./certs:/app/certs
```

The certificate is reused until fewer than 30 days remain, then reissued (and the `certName` in your derpmap must be updated again). The trade-off is a longer-lived private key on disk.

### Use Your Own SSL Certificates

1. Set `DERP_SELF_CERT=false` and `DERP_CERTMODE=manual` in your environment configuration
2. Mount your certificate as `/app/certs/<DERP_HOST>.crt`
3. Mount your private key as `/app/certs/<DERP_HOST>.key`

Note that you should replace `<DERP_HOST>` with what you set in `DERP_HOST` environment variable.

(e.g., if you set `DERP_HOST=192.168.1.100`, you should mount into `/app/certs/192.168.1.100.crt` and `/app/certs/192.168.1.100.key`).

Example with your own certificates:

```yaml
services:
  derper:
    image: ghcr.io/clyecao/ip-derper:latest
    container_name: derper
    restart: unless-stopped
    ports:
      - "443:443"
      - "3478:3478/udp"
    environment:
      - DERP_HOST=127.0.0.1 # Your server's public IP
      - DERP_SELF_CERT=false
    volumes:
      - /path/to/your/cert.crt:/app/certs/127.0.0.1.crt # CER file (/path/to/your/cert.cer) is also supported, but you should mount as /app/certs/127.0.0.1.crt
      - /path/to/your/key.key:/app/certs/127.0.0.1.key
```


### Manual Compilation

```bash
# Clone the repository
git clone https://github.com/clyecao/ip-derper.git
cd ip-derper

docker build -t ip-derper .
```

## Verifying the image

Every published image is built from the commit recorded in its labels and signed with cosign via GitHub's OIDC issuer:

```bash
cosign verify ghcr.io/clyecao/ip-derper:latest \
  --certificate-identity-regexp '^https://github.com/clyecao/ip-derper/' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

Signatures are stored in the sigstore bundle format, so verifying needs cosign v3 or newer.

```bash
# Which Tailscale release is inside this image? (set by CI; local builds only have the file)
docker inspect --format '{{ index .Config.Labels "com.ip-derper.tailscale-ref" }}' ghcr.io/clyecao/ip-derper:latest
docker run --rm ghcr.io/clyecao/ip-derper:latest cat /app/tailscale-commit

# Provenance and SBOM attestations
docker buildx imagetools inspect ghcr.io/clyecao/ip-derper:latest
```

Pin by digest for production use, and let Dependabot/Renovate move it deliberately:

```yaml
    image: ghcr.io/clyecao/ip-derper@sha256:<digest>
```

## Configuration

The DERP server can be configured through environment variables:

| Environment Variable | Description | Optional/Required | Allowed Values |
| --- | --- | --- | --- |
| `DERP_HOST` | The hostname for the DERP server (optional, IP or domain) | Optional | Valid IP address or domain name (e.g., `192.168.1.100` or `example.com`) |
| `DERP_STUN` | Enable STUN service | **Required** | `true` or `false` |
| `DERP_VERIFY_CLIENTS` | Whether to allow other clients to use this DERP server | **Required** | `true` or `false` |
| `DERP_SELF_CERT` | Whether to generate a self-signed certificate at startup (manual mode only) | Optional | `true` (default) or `false` |
| `DERP_CERTMODE` | Certificate mode | Optional | `manual` (default) or `letsencrypt` |
| `DERP_ACME_IP_CERTS` | Request Let's Encrypt certificates for the server's IPs (implies `DERP_CERTMODE=letsencrypt`, needs port 80) | Optional | `true` or `false` (default) |
| `DERP_CERT_REUSE` | Reuse an existing self-signed certificate instead of reissuing on every start | Optional | `true` or `false` (default) |

## Technical Details

### Dockerfile

The included Dockerfile builds a minimal image based on Alpine Linux. It will:

- Track the current minor line of both base images, so patch releases are picked up without a digest bump
- Resolve the newest Tailscale release tag at build time (pre-releases excluded), verify it against the expected commit when one is supplied, and compile with `-trimpath`
- Record the Go version and Tailscale commit inside the image at `/app/go-version` and `/app/tailscale-commit`
- Automatically generate self-signed certificates using the included `build_cert.sh` script

### Certificate build script

`build_cert.sh` runs at container start when `DERP_SELF_CERT=true` and `DERP_CERTMODE=manual`. It creates:

- An ECDSA secp384r1 private key
- A certificate signed with SHA-384, valid for 365 days
- Subject Alternative Names for both the DNS name and IP form of `DERP_HOST`
- Proper certificate extensions for web server usage

It prints `derp-cert-name=sha256-raw:...` for your derpmap.

### GitHub Actions Workflow

The repository includes a GitHub Actions workflow for automatic Docker image publishing. It:

- Rebuilds on the 15th of each month and on every push to `main`, resolving the newest Tailscale release tag at build time
- Uses the current major version of each action
- Builds and pushes `latest` for the main branch
- Publishes SBOM and provenance attestations
- Signs images using cosign for security

## Contributing

Contributions are welcome! Please fork the repository and submit a pull request with your changes.

## License

This project is licensed under the [Apache License 2.0](LICENSE).

Usage of [Tailscale code](https://github.com/tailscale/tailscale) is licensed under its respective license.
