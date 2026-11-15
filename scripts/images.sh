#!/usr/bin/env bash
# Build Jib (distroless, sem Docker daemon) dos serviços de um projeto para o registry local.
# Grava os digests em .build/<projeto>.images.yaml, consumido por scripts/deploy.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
source platform/versions.env
export JIB_VERSION JIB_BASE_IMAGE
project=${1:?uso: images.sh <projeto>}
ROOT=$PWD REGISTRY=${REGISTRY:-localhost:5001}
mkdir -p .build; out=".build/$project.images.yaml"; echo "services:" > "$out"
found=0
while IFS=$'\t' read -r proj svc repo gpath; do
  [[ "$proj" == "$project" ]] || continue; found=1
  [[ -d "$repo" ]] || { echo "repositório $repo não encontrado (clone os projetos lado a lado)" >&2; exit 1; }
  tag=$(git -C "$repo" rev-parse --short=12 HEAD)
  image="$REGISTRY/$project/$svc:$tag"
  echo "==> $svc ($image)"
  (cd "$repo" && ./gradlew -q --no-configuration-cache -I "$ROOT/platform/build/jib.init.gradle" "$gpath:jib" \
     -Djib.to.image="$image" -Djib.allowInsecureRegistries=true -Djib.console=plain)
  digest=$(cat "$repo/$(echo "${gpath#:}" | tr : /)/build/jib-image.digest")
  printf '  %s:\n    image: { tag: "%s", digest: "%s" }\n' "$svc" "$tag" "$digest" >> "$out"
done < <(grep -v '^#' platform/catalog.tsv)
[[ $found == 1 ]] || { echo "projeto $project não está em platform/catalog.tsv" >&2; exit 1; }
cat "$out"
