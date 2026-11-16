#!/usr/bin/env bash
# Promoção entre ambientes = copiar images.yaml (digests já validados) de um ambiente para o próximo, num PR.
# Uso: scripts/promote.sh dev staging [projeto...]   (sem projetos: todos que existem nos dois ambientes)
# Com remote GitHub, abre o PR (gh). Sem remote, deixa a branch local pronta para revisão.
set -euo pipefail
cd "$(dirname "$0")/.."
from=${1:?uso: promote.sh <de> <para> [projeto...]} to=${2:?uso: promote.sh <de> <para> [projeto...]}; shift 2
case "$from>$to" in dev\>staging|staging\>prod) ;; *) echo "promoção só dev→staging ou staging→prod" >&2; exit 1 ;; esac
projects=("$@"); [[ ${#projects[@]} -gt 0 ]] || projects=($(cd "environments/$to" && ls -d */ | tr -d /))
changed=()
for p in "${projects[@]}"; do
  src="environments/$from/$p/images.yaml" dst="environments/$to/$p/images.yaml"
  [[ -f "$src" && -d "environments/$to/$p" ]] || { echo "sem $src ou environments/$to/$p" >&2; exit 1; }
  cmp -s "$src" "$dst" && continue
  cp "$src" "$dst"; changed+=("$p")
done
[[ ${#changed[@]} -gt 0 ]] || { echo "nada a promover: $to já tem os digests de $from"; exit 0; }
branch="promote/$from-to-$to-$(date +%Y%m%d%H%M%S)"
base=$(git rev-parse --abbrev-ref HEAD)
git switch -q -c "$branch"
git add environments/"$to"
git commit -q -m "promote($to): ${changed[*]} a partir de $from" -m "$(git diff HEAD~1 --stat -- environments/"$to")"
if git remote get-url origin >/dev/null 2>&1 && command -v gh >/dev/null; then
  git push -q -u origin "$branch"
  gh pr create --base "$base" --head "$branch" --title "promote($to): ${changed[*]}" \
    --body "Digests copiados de \`environments/$from\`. O CI renderiza e valida o ambiente $to; prod exige revisão (CODEOWNERS)."
else
  echo "branch $branch criada (sem remote): revise com 'git diff $base..$branch' e faça o merge."
fi
git switch -q "$base"
