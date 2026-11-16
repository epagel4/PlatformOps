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

# Supply chain e políticas (Fases 6–7): binário ou tarball + arquivo de checksums do release.
fetch_sums() { # nome versão url_do_asset url_dos_checksums [membro_do_tar]
  local name=$1 ver=$2 url=$3 sums=$4 member=${5:-} stamp="$BIN/.$1-$2"
  [[ -f "$stamp" && -x "$BIN/$name" ]] && return 0
  local tmp asset want; tmp=$(mktemp -d); asset=${url##*/}
  curl -fsSL "$url" -o "$tmp/$asset"
  want=$(curl -fsSL "$sums" | awk -v f="$asset" '$2 == f || $2 == "*"f || $2 == "./"f {print $1}')
  [[ -n "$want" && "$(sha256 "$tmp/$asset")" == "$want" ]] || { echo "checksum inválido para $name" >&2; exit 1; }
  if [[ "$asset" == *.zip ]]; then unzip -q -o "$tmp/$asset" "$member" -d "$tmp" && mv "$tmp/$member" "$BIN/$name"
  elif [[ -n "$member" ]]; then tar -xzf "$tmp/$asset" -C "$tmp" "$member" && mv "$tmp/$member" "$BIN/$name"; else mv "$tmp/$asset" "$BIN/$name"; fi
  chmod +x "$BIN/$name"; rm -f "$BIN/.$name-"*; touch "$stamp"; rm -rf "$tmp"
  echo "instalado $name $ver"
}
gh_rel() { echo "https://github.com/$1/releases/download/$2"; }
TOS=$OS; [[ $OS == darwin ]] && TOS=macOS; TARCH=$(echo "$ARCH" | sed 's/amd64/64bit/;s/arm64/ARM64/')
fetch_sums cosign "$COSIGN_VERSION" "$(gh_rel sigstore/cosign "$COSIGN_VERSION")/cosign-$OS-$ARCH" "$(gh_rel sigstore/cosign "$COSIGN_VERSION")/cosign_checksums.txt"
fetch_sums syft "$SYFT_VERSION" "$(gh_rel anchore/syft "$SYFT_VERSION")/syft_${SYFT_VERSION#v}_${OS}_$ARCH.tar.gz" "$(gh_rel anchore/syft "$SYFT_VERSION")/syft_${SYFT_VERSION#v}_checksums.txt" syft
fetch_sums trivy "$TRIVY_VERSION" "$(gh_rel aquasecurity/trivy "$TRIVY_VERSION")/trivy_${TRIVY_VERSION#v}_${TOS}-$TARCH.tar.gz" "$(gh_rel aquasecurity/trivy "$TRIVY_VERSION")/trivy_${TRIVY_VERSION#v}_checksums.txt" trivy
fetch_sums kyverno "$KYVERNO_VERSION" "$(gh_rel kyverno/kyverno "$KYVERNO_VERSION")/kyverno-cli_${KYVERNO_VERSION}_${OS}_$ARCH.tar.gz" "$(gh_rel kyverno/kyverno "$KYVERNO_VERSION")/checksums.txt" kyverno
fetch_sums kubectl-argo-rollouts "$ROLLOUTS_VERSION" "$(gh_rel argoproj/argo-rollouts "$ROLLOUTS_VERSION")/kubectl-argo-rollouts-$OS-$ARCH" "$(gh_rel argoproj/argo-rollouts "$ROLLOUTS_VERSION")/argo-rollouts-checksums.txt"
fetch_sums kubeconform "$KUBECONFORM_VERSION" "$(gh_rel yannh/kubeconform "$KUBECONFORM_VERSION")/kubeconform-$OS-$ARCH.tar.gz" "$(gh_rel yannh/kubeconform "$KUBECONFORM_VERSION")/CHECKSUMS" kubeconform
fetch_sums sloth "$SLOTH_VERSION" "$(gh_rel slok/sloth "$SLOTH_VERSION")/sloth-$OS-$ARCH" "$(gh_rel slok/sloth "$SLOTH_VERSION")/checksums.txt"
TF=https://releases.hashicorp.com/terraform/$TERRAFORM_VERSION
fetch_sums terraform "$TERRAFORM_VERSION" "$TF/terraform_${TERRAFORM_VERSION}_${OS}_$ARCH.zip" "$TF/terraform_${TERRAFORM_VERSION}_SHA256SUMS" terraform
fetch_sums tflint "$TFLINT_VERSION" "$(gh_rel terraform-linters/tflint "$TFLINT_VERSION")/tflint_${OS}_$ARCH.zip" "$(gh_rel terraform-linters/tflint "$TFLINT_VERSION")/checksums.txt" tflint
fetch_sums infracost "$INFRACOST_VERSION" "$(gh_rel infracost/infracost "$INFRACOST_VERSION")/infracost-$OS-$ARCH.tar.gz" "$(gh_rel infracost/infracost "$INFRACOST_VERSION")/infracost-$OS-$ARCH.tar.gz.sha256" infracost-$OS-$ARCH
[[ "${1:-}" == --no-docker ]] && exit 0   # CI: só ferramentas, sem cluster
command -v docker >/dev/null && docker info >/dev/null 2>&1 || { echo "Docker não está rodando" >&2; exit 1; }
