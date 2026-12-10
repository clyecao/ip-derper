[简体中文](README.cn.md)

# Tailscale IP Derper

A [Tailscale](https://github.com/tailscale/tailscale) DERP server for Linux and Docker, using self-signed certificates for servers without domains.

<p align="center">
  <a href="https://github.com/clyecao/ip-derper/actions/workflows/docker-publish.yml"><img src="https://github.com/clyecao/ip-derper/actions/workflows/docker-publish.yml/badge.svg" alt="Docker"></a>
  <img src="https://img.shields.io/github/license/clyecao/ip-derper" alt="GitHub License">
</p>


## Features

- Rolling release with latest Tailscale code
- Automatic self-signed certificate generation (or use your own certificates)
- Easy to configure

## Prerequisites

- Linux with systemd for native deployment, or Docker / Podman for containers
- Or **Go 1.27.3+** (or **Go 1.26.10+** on the 1.26 branch) for manual compilation

> **Security note:** Go 1.27.3 / 1.26.10 are the first releases that distrust the compromised intermediate CAs ([CVE-2026-111943](https://pkg.go.dev/vuln/GO-2026-6809)). The mitigation is compiled into the binary, so after upgrading the Go toolchain you must **recompile** derper — upgrading the toolchain alone leaves already-built binaries exposed.

## Installation

### Linux binary deployment (no Docker required)

Use this on an Ubuntu or Debian VPS with systemd. [Releases](https://github.com/clyecao/ip-derper/releases) include amd64 (x86_64) and arm64 (aarch64) binaries. Run these commands in an empty directory on the VPS to download and verify the pinned release. The host needs curl, tar and coreutils.

```bash
version=v0.1.0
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

### Use Your Own SSL Certificates

Let's Encrypt now [supports IP certificates](https://letsencrypt.org/2025/07/01/issuing-our-first-ip-address-certificate), so you can use them instead of auto-generated self-signed certificates.

1. Set `DERP_SELF_CERT=false` in your environment configuration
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

## Configuration

The DERP server can be configured through environment variables:

| Environment Variable | Description | Optional/Required | Allowed Values |
| --- | --- | --- | --- |
| `DERP_HOST` | The hostname for the DERP server (optional, IP or domain) | Optional | Valid IP address or domain name (e.g., `192.168.1.100` or `example.com`) |
| `DERP_STUN` | Enable STUN service | **Required** | `true` or `false` |
| `DERP_VERIFY_CLIENTS` | Whether to allow other clients to use this DERP server | **Required** | `true` or `false` |
| `DERP_SELF_CERT` | Whether to automatically generate self-signed certificates | Optional | `true` (default) or `false` |

## Technical Details

### Dockerfile

The included Dockerfile builds a minimal image based on Alpine Linux. It will:

- Download Tailscale DERP server code from GitHub and compile DERP server binary
- Automatically generate self-signed certificates using the included `build_cert.sh` script
- Optimize for size and performance

### Certificate build script

The `build_cert.sh` script automatically generates self-signed certificates when the container starts. It creates:

- A 2048-bit RSA private key
- A certificate with ECDSA secp384r1 curve and SHA-384 signature
- Subject Alternative Name (SAN) for the configured hostname
- Proper certificate extensions for web server usage

### GitHub Actions Workflow

The repository includes a GitHub Actions workflow for automatic Docker image publishing. It:

- Builds and pushes a `latest` tag image for the main branch
- Signs images using cosign for security

## Contributing

Contributions are welcome! Please fork the repository and submit a pull request with your changes.

## License

This project is licensed under the [Apache License 2.0](LICENSE).

Usage of [Tailscale code](https://github.com/tailscale/tailscale) is licensed under its respective license.
