#!/bin/sh
# Run on a build machine with Go 1.27.5, Git and GNU tar.
set -eu
out=$(mkdir -p "${1:?Usage: build-release.sh OUTPUT_DIRECTORY}" && cd "$1" && pwd)
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
upstream=v1.106.7
commit=d2641f8fb86254fe12d145ff57e6846603ef0257

git clone --quiet --depth 1 --branch "$upstream" https://github.com/tailscale/tailscale.git "$work/tailscale"
cd "$work/tailscale"
test "$(git rev-parse HEAD)" = "$commit"
export GOTOOLCHAIN=local CGO_ENABLED=0
test "$(go env GOVERSION)" = go1.27.5
epoch=$(git show -s --format=%ct HEAD)
for arch in amd64 arm64; do
    name="ip-derper-linux-$arch"
    bundle="$work/$name"
    mkdir -p "$bundle/licenses"
    GOOS=linux GOARCH="$arch" ./build_dist.sh --strip -trimpath -o "$bundle/ip-derper" ./cmd/derper
    install -m 644 "$root/packaging/ip-derper@.service" "$bundle/"
    install -m 644 "$root/LICENSE" "$bundle/licenses/ip-derper.txt"
    install -m 644 LICENSE "$bundle/licenses/tailscale.txt"
    go version -m "$bundle/ip-derper" | awk '$1 == "dep" { print $2 }' > "$work/modules"
    xargs go list -m -f '{{.Path}} {{.Dir}}' < "$work/modules" > "$work/module-dirs"
    while read -r module dir; do
        dest="$bundle/licenses/$module"
        mkdir -p "$dest"
        find "$dir" -maxdepth 1 -type f \
            \( -iname 'license*' -o -iname 'copying*' -o -iname 'notice*' \) \
            -exec cp '{}' "$dest/" \;
    done < "$work/module-dirs"
    install -m 644 "$(go env GOROOT)/LICENSE" "$bundle/licenses/go.txt"
    tar --sort=name --mtime="@$epoch" --owner=0 --group=0 --numeric-owner \
        -czf "$out/$name.tar.gz" -C "$work" "$name"
done
cd "$out"
sha256sum ip-derper-linux-amd64.tar.gz ip-derper-linux-arm64.tar.gz > SHA256SUMS
