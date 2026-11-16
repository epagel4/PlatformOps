#!/usr/bin/env bash
# Build Jib (distroless, sem Docker daemon) dos serviços de um projeto para o registry local.
# Grava tag e digest em environments/<env>/<projeto>/images.yaml: é esse arquivo que o Argo CD lê (commit + push).
# Idempotente: se a tag (commit do repositório do serviço) já está no registry e no images.yaml, não rebuilda.
set -euo pipefail
cd "$(dirname "$0")/.."
source platform/versions.env
export JIB_VERSION JIB_BASE_IMAGE
project=${1:?uso: images.sh <projeto> [ambiente]} env=${2:-dev}
ROOT=$PWD REGISTRY=${REGISTRY:-localhost:5001}
out="environments/$env/$project/images.yaml"; mkdir -p "$(dirname "$out")"
tmp=$(mktemp); trap 'rm -f "$tmp"' EXIT
printf '# Gerado por scripts/images.sh (local) ou pelo CI. Promoção = copiar este arquivo para o próximo ambiente por PR.\nservices:\n' > "$tmp"
found=0
while IFS=$'\t' read -r proj svc repo gpath; do
  [[ "$proj" == "$project" ]] || continue; found=1
  [[ -d "$repo" ]] || { echo "repositório $repo não encontrado (clone os projetos lado a lado)" >&2; exit 1; }
  tag=$(git -C "$repo" rev-parse --short=12 HEAD)
  [[ -z "$(git -C "$repo" status --porcelain --untracked-files=no | grep -vE " (.*/)?(\.gradle|build)/")" ]] || tag="$tag-dirty"   # o instapay versiona .gradle/ e build/
  image="$REGISTRY/$project/$svc:$tag"
  old=$(python3 -c 'import re,sys; m=re.search(r"\n  %s:\n    image: \{ tag: \"([^\"]+)\", digest: \"([^\"]+)\"" % sys.argv[2], open(sys.argv[1]).read()); print(m.group(1)+" "+m.group(2) if m else "")' "$out" "$svc" 2>/dev/null || true)
  remote=$(curl -sfI -H 'Accept: application/vnd.oci.image.index.v1+json' -H 'Accept: application/vnd.docker.distribution.manifest.list.v2+json' "http://$REGISTRY/v2/$project/$svc/manifests/$tag" | tr -d '\r' | awk -F': ' 'tolower($1)=="docker-content-digest"{print $2}' || true)
  if [[ "$tag" != *-dirty && -n "$remote" && "$old" == "$tag $remote" ]]; then
    echo "==> $svc ($image) já publicado, sem rebuild"; digest=$remote
  else
    echo "==> $svc ($image)"
    (cd "$repo" && ./gradlew -q --no-configuration-cache -I "$ROOT/platform/build/jib.init.gradle" "$gpath:jib" \
       -Djib.to.image="$image" -Djib.allowInsecureRegistries=true -Djib.console=plain)
    digest=$(cat "$repo/$(echo "${gpath#:}" | tr : /)/build/jib-image.digest")
  fi
  # Sem assinatura não há deploy (Kyverno): SBOM, scan e assinatura acontecem aqui, antes do digest ir para o Git.
  scripts/sign.sh "$REGISTRY/$project/$svc@$digest" >&2
  printf '  %s:\n    image: { tag: "%s", digest: "%s" }\n' "$svc" "$tag" "$digest" >> "$tmp"
done < <(grep -v '^#' platform/catalog.tsv)
[[ $found == 1 ]] || { echo "projeto $project não está em platform/catalog.tsv" >&2; exit 1; }
mv "$tmp" "$out"; trap - EXIT
cat "$out"
git diff --quiet -- "$out" 2>/dev/null || echo "AVISO: $out mudou. O Argo CD só aplica depois do commit em main." >&2
