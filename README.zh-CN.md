[English](README.md)

# Tailscale IP Derper

适用于无域名的服务器的 [Tailscale](https://github.com/tailscale/tailscale) DERP 服务器，支持 Linux 二进制和 Docker 部署，使用自签名证书实现。

<p align="center">
  <a href="https://github.com/clyecao/ip-derper/actions/workflows/docker-publish.yml"><img src="https://github.com/clyecao/ip-derper/actions/workflows/docker-publish.yml/badge.svg" alt="Docker"></a>
  <img src="https://img.shields.io/github/license/clyecao/ip-derper" alt="GitHub License">
</p>

## 功能

- 构建时取 Tailscale 最新 **release**（而不是 `main` 开发分支），每月重建一次
- 基础镜像自动跟进补丁
- 自动生成自签名证书，也支持自带证书或 Let's Encrypt IP 证书
- 镜像使用 cosign（keyless）签名，附带 SBOM 与 SLSA provenance

## 环境要求

- 二进制部署：Linux 和 systemd；容器部署：Docker / Podman
- 手动编译需要 **Go 1.27.5+**（或 1.26 分支的 **Go 1.26.12+**）

> **安全提示：** Go 1.27.3 / 1.26.10 是首批将涉事中间 CA 列入不信任清单的版本（[CVE-2026-111943](https://pkg.go.dev/vuln/GO-2026-6809)、[TS-2026-013](https://tailscale.com/security-bulletins)）。该防护是编译进二进制的，因此升级工具链后必须**重新编译** derper，仅升级工具链而沿用旧二进制仍然处于受影响状态。当前版本为 Go 1.27.5 / 1.26.12；本镜像每月从最新 release 重建，会自动跟上这类修复，不需要你手动重编。

## 安装

### Linux 二进制部署（无需 Docker）

适用于带 systemd 的 Ubuntu / Debian VPS，[发布页](https://github.com/clyecao/ip-derper/releases) 提供 amd64（x86_64）和 arm64（aarch64）版本。下面的命令在 VPS 上下载并校验固定版本。在一个空目录里运行，VPS 只需 curl、tar 和系统自带的 coreutils。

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

先用 `tailscale status` 确认 VPS 已加入你的 tailnet。服务默认通过本机 tailscaled 验证客户端。将下面的示例地址换成 VPS 的**公网 IPv4**，放行 TCP 443 和 UDP 3478。如果旧 Docker 容器正在使用这些端口，先停止它。

```bash
DERP_IP=203.0.113.10
sudo systemctl enable --now "ip-derper@$DERP_IP.service"
sudo journalctl -u "ip-derper@$DERP_IP.service" -n 30 --no-pager
```

首次启动时，derper 会生成自签证书。日志中的 JSON 包含 `HostName` 和 `CertName: sha256-raw:…`。按 [Tailscale 自定义 DERP 指南](https://tailscale.com/kb/1118/custom-derp-servers) 将这个节点加入现有策略的 `derpMap.Regions`，再在另一台客户端运行 `tailscale netcheck` 检查中继延迟。证书和节点密钥保存在 `/var/lib/ip-derper-<公网IPv4>/`，重启后继续使用。若已在用 Docker 自签证书，新生成的证书需要在策略中更新指纹。

升级时重新执行下载和安装步骤，再运行 `sudo systemctl restart "ip-derper@$DERP_IP.service"`。停用服务可运行 `sudo systemctl disable --now "ip-derper@$DERP_IP.service"`。构建机使用 Go 1.27.5 运行 `packaging/build-release.sh ./dist` 可生成同样格式的发布包。

### 使用 Docker / Podman（推荐）

```bash
# 拉取最新镜像
docker pull ghcr.io/clyecao/ip-derper:latest

# 运行容器
docker run -d --name ip-derper -p 443:443 -p 3478:3478/udp ghcr.io/clyecao/ip-derper:latest
```

### 使用 Docker Compose / Podman Compose

示例 `docker-compose.yml` 如下：

```yaml
services:
  derper:
    image: ghcr.io/clyecao/ip-derper:latest
    container_name: derper # 容器名称任意
    restart: unless-stopped
    ports:
      - "443:443" # DERP 服务器端口
      - "3478:3478/udp" # STUN 端口
    environment:
      - DERP_HOST=127.0.0.1 # 改成服务器公网 IP
      - DERP_VERIFY_CLIENTS=false # 如果你不希望其他人使用此 DERP 服务器，将其设置为 true 并把你的服务器添加到你的 Tailscale 网络中
```

## 证书

用 IP 直连的 DERP 服务器总得有一张证书。下面三个方案，按推荐程度排序。

### 一、Let's Encrypt IP 证书（最佳，需要 80 端口）

[Let's Encrypt 已支持 IP 证书](https://letsencrypt.org/2025/07/01/issuing-our-first-ip-address-certificate)，derper 可以自动申请并续期。这类证书有效期约 6 天，按需续签。

```yaml
    ports:
      - "443:443"
      - "80:80"      # ACME HTTP-01 校验需要
      - "3478:3478/udp"
    environment:
      - DERP_HOST=203.0.113.10
      - DERP_SELF_CERT=false
      - DERP_CERTMODE=letsencrypt
      - DERP_ACME_IP_CERTS=true
```

前提是 Let's Encrypt 能访问该 IP 的 80 端口。由于证书由公共 CA 签发，**derpmap 里不需要填 `certName`**，续期时也没有任何东西需要跟着改。

### 二、自签 + 每次启动换证书（默认）

容器每次启动都会新签一张 ECDSA P-384 证书，有效期 365 天，不复用旧证书。私钥只存在于该容器的可写层里。

代价是证书变了，derpmap 里的 `certName` 也要跟着变。启动日志里有一行可直接 grep 的指纹：

```bash
docker logs ip-derper 2>&1 | grep derp-cert-name
# derp-cert-name=sha256-raw:82dd15e5...
```

把这个值填进 DERP 节点的 `certName`，然后重启 Tailscale 客户端（或等 derpmap 下发）。**忘了改这一步，是自建 DERP 节点"重启后静默失效"最常见的原因**——客户端会回落到公共 DERP，你不一定马上发现。

### 三、自签 + 跨重启复用

如果你希望指纹只固定一次，设置 `DERP_CERT_REUSE=true` 并把 `/app/certs` 挂成卷：

```yaml
    environment:
      - DERP_CERT_REUSE=true
    volumes:
      - ./certs:/app/certs
```

证书会被复用，直到剩余有效期不足 30 天才重新签发（届时 derpmap 里的 `certName` 需要再改一次）。代价是私钥在磁盘上存在的时间更长。

### 使用您自己的 SSL 证书

1. 设置 `DERP_SELF_CERT=false` 和 `DERP_CERTMODE=manual`
2. 将证书挂载到 `/app/certs/<DERP_HOST>.crt`
3. 将私钥挂载到 `/app/certs/<DERP_HOST>.key`

`<DERP_HOST>` 指你配置的 `DERP_HOST` 的值。

（例如，如果你设置 `DERP_HOST=192.168.1.100`，你需要挂载到 `/app/certs/192.168.1.100.crt` 和 `/app/certs/192.168.1.100.key`）。

示例：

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
      - DERP_HOST=127.0.0.1 # 服务器公网 IP
      - DERP_SELF_CERT=false
    volumes:
      - /path/to/your/cert.crt:/app/certs/127.0.0.1.crt # CER 文件 (/path/to/your/cert.cer) 需要挂载为 /app/certs/127.0.0.1.crt
      - /path/to/your/key.key:/app/certs/127.0.0.1.key
```

### 手动构建

```bash
# 克隆仓库
git clone https://github.com/clyecao/ip-derper.git
cd ip-derper

docker build -t ip-derper .
```

## 校验镜像

每次发布的镜像都可用 cosign（GitHub OIDC）验签，镜像标签里记录了构建所依据的上游版本：

```bash
cosign verify ghcr.io/clyecao/ip-derper:latest \
  --certificate-identity-regexp '^https://github.com/clyecao/ip-derper/' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

签名以 sigstore bundle 格式存储，校验需要 cosign v3 或更新版本。

```bash
# 这个镜像里是哪个 Tailscale 版本？（CI 构建会写标签；本地构建只有文件）
docker inspect --format '{{ index .Config.Labels "com.ip-derper.tailscale-ref" }}' ghcr.io/clyecao/ip-derper:latest
docker run --rm ghcr.io/clyecao/ip-derper:latest cat /app/tailscale-commit

# provenance 与 SBOM
docker buildx imagetools inspect ghcr.io/clyecao/ip-derper:latest
```

生产环境建议按 digest 固定，交给 Dependabot / Renovate 有节奏地推进：

```yaml
    image: ghcr.io/clyecao/ip-derper@sha256:<digest>
```

## 配置

| 环境变量 | 描述 | 可选/必需 | 允许值 |
| --- | --- | --- | --- |
| `DERP_HOST` | DERP 服务器的主机名（可选，IP 或域名） | 可选 | 有效的 IP 地址或域名（例如 `192.168.1.100` 或 `example.com`） |
| `DERP_STUN` | 启用 STUN 服务 | **必需** | `true` 或 `false` |
| `DERP_VERIFY_CLIENTS` | 是否允许其他客户端使用此 DERP 服务器 | **必需** | `true` 或 `false` |
| `DERP_SELF_CERT` | 启动时是否生成自签证书（仅 manual 模式） | 可选 | `true`（默认）或 `false` |
| `DERP_CERTMODE` | 证书模式 | 可选 | `manual`（默认）或 `letsencrypt` |
| `DERP_ACME_IP_CERTS` | 为服务器 IP 申请 Let's Encrypt 证书（隐含 `DERP_CERTMODE=letsencrypt`，需要 80 端口） | 可选 | `true` 或 `false`（默认） |
| `DERP_CERT_REUSE` | 复用已有自签证书，而不是每次启动重签 | 可选 | `true` 或 `false`（默认） |

## 技术细节

### Dockerfile

Dockerfile 会在 Alpine Linux 基础上构建一个最小镜像。执行步骤包括：

- 两个基础镜像只固定到次版本线，补丁版本自动跟上，不需要手动改 digest
- 构建时解析最新的 Tailscale release tag（排除预发布），若传入了预期 commit 则校验，然后用 `-trimpath` 编译
- 把 Go 版本与 Tailscale commit 写进镜像（`/app/go-version`、`/app/tailscale-commit`）
- 使用内置的 `build_cert.sh` 脚本生成自签名证书

### 证书构建脚本

`build_cert.sh` 在容器启动且 `DERP_SELF_CERT=true`、`DERP_CERTMODE=manual` 时运行。它会创建：

- 一个 ECDSA secp384r1 私钥
- 一个使用 SHA-384 签名、有效期 365 天的证书
- 同时包含 DNS 与 IP 两种形式的主题备用名称 (SAN)
- 适用于 Web 服务器使用的证书扩展

并在最后打印 `derp-cert-name=sha256-raw:...`，供 derpmap 使用。

### GitHub Actions 工作流

仓库包含一个用于自动 Docker 镜像发布的 GitHub Actions 工作流。它会：

- 每月 15 日以及在 main 分支有 push 时重建；构建时解析最新的 Tailscale release tag
- 所有 action 使用当前主版本
- 为 main 分支推送 `latest` 标签
- 发布 SBOM 与 provenance
- 使用 cosign 签署镜像以确保安全性

## 贡献

fork 改完然后开 PR 即可。我们欢迎任何积极贡献。

## 许可证

本项目使用 [Apache License 2.0](LICENSE) 许可证。

[Tailscale 代码](https://github.com/tailscale/tailscale) 的使用根据其自己的许可证。
