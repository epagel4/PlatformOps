#!/usr/bin/env bash
# Baixa kind, kubectl e helm nas versões pinadas para ./.bin, conferindo o sha256 publicado por cada projeto.
set -euo pipefail
cd "$(dirname "$0")/.."
source platform/versions.env
BIN=.bin; mkdir -p "$BIN"
OS=$(uname -s | tr '[:upper:]' '[:lower:]')
ARCH=$(uname -m); case "$ARCH" in x86_64) ARCH=amd64;; aarch64|arm64) ARCH=arm64;; esac
sha256() { if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1; }

fetch() { # nome versão url url_sha256
  local name=$1 ver=$2 url=$3 sumurl=$4 stamp="$BIN/.$1-$2"
  [[ -f "$stamp" && -x "$BIN/$name" ]] && return 0
  local tmp; tmp=$(mktemp -d)
  curl -fsSL "$url" -o "$tmp/dl"
  local want; want=$(curl -fsSL "$sumurl" | awk '{print $1}')
  [[ "$(sha256 "$tmp/dl")" == "$want" ]] || { echo "checksum inválido para $name" >&2; exit 1; }
  if [[ "$url" == *.tar.gz ]]; then tar -xzf "$tmp/dl" -C "$tmp" && mv "$tmp/$OS-$ARCH/$name" "$BIN/$name"; else mv "$tmp/dl" "$BIN/$name"; fi
  chmod +x "$BIN/$name"; rm -f "$BIN/.$name-"*; touch "$stamp"; rm -rf "$tmp"
  echo "instalado $name $ver"
}

fetch kind "$KIND_VERSION" "https://github.com/kubernetes-sigs/kind/releases/download/$KIND_VERSION/kind-$OS-$ARCH" \
  "https://github.com/kubernetes-sigs/kind/releases/download/$KIND_VERSION/kind-$OS-$ARCH.sha256sum"
fetch kubectl "$KUBECTL_VERSION" "https://dl.k8s.io/release/$KUBECTL_VERSION/bin/$OS/$ARCH/kubectl" \
  "https://dl.k8s.io/release/$KUBECTL_VERSION/bin/$OS/$ARCH/kubectl.sha256"
fetch helm "$HELM_VERSION" "https://get.helm.sh/helm-$HELM_VERSION-$OS-$ARCH.tar.gz" \
  "https://get.helm.sh/helm-$HELM_VERSION-$OS-$ARCH.tar.gz.sha256sum"
# helm-unittest: o hook de instalação do plugin quebra no macOS (sha256sum GNU); instalamos o pacote da plataforma e verificamos nós mesmos.
export HELM_PLUGINS="$PWD/$BIN/helm-plugins"
if [[ ! -f "$HELM_PLUGINS/.unittest-$HELM_UNITTEST_VERSION" ]]; then
  base="https://github.com/helm-unittest/helm-unittest/releases/download/v$HELM_UNITTEST_VERSION"
  pkg="helm-unittest-${OS/darwin/macos}-$ARCH-$HELM_UNITTEST_VERSION.tgz"
  tmp=$(mktemp -d); curl -fsSL "$base/$pkg" -o "$tmp/$pkg"
  want=$(curl -fsSL "$base/helm-unittest-checksum.sha" | awk -v f="$pkg" '$2 ~ f"$" {print $1}')
  [[ -n "$want" && "$(sha256 "$tmp/$pkg")" == "$want" ]] || { echo "checksum inválido para $pkg" >&2; exit 1; }
  rm -rf "$HELM_PLUGINS/unittest"; mkdir -p "$HELM_PLUGINS/unittest"; tar -xzf "$tmp/$pkg" -C "$HELM_PLUGINS/unittest"
  touch "$HELM_PLUGINS/.unittest-$HELM_UNITTEST_VERSION"; rm -rf "$tmp"; echo "instalado helm-unittest $HELM_UNITTEST_VERSION"
fi
command -v docker >/dev/null && docker info >/dev/null 2>&1 || { echo "Docker não está rodando" >&2; exit 1; }
