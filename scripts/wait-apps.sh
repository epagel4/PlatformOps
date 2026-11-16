#!/usr/bin/env bash
# Espera todas as Applications do Argo CD ficarem Synced + Healthy (ou estoura o timeout com o estado de cada uma).
set -euo pipefail
CTX=${CTX:-kind-platformops} TIMEOUT=${TIMEOUT:-900}
deadline=$(( $(date +%s) + TIMEOUT ))
while :; do
  st=$(kubectl --context "$CTX" -n argocd get applications.argoproj.io -o jsonpath='{range .items[*]}{.metadata.name} {.status.sync.status} {.status.health.status}{"\n"}{end}' 2>/dev/null || true)
  n=$(printf '%s\n' "$st" | grep -c . || true)
  bad=$(printf '%s\n' "$st" | grep -v ' Synced Healthy$' | grep . || true)
  if [[ $n -gt 1 && -z "$bad" ]]; then printf '%s\n' "$st"; echo "==> $n Applications Synced/Healthy"; exit 0; fi
  if (( $(date +%s) > deadline )); then printf '%s\n' "$st"; echo "timeout esperando Applications" >&2; exit 1; fi
  sleep 10
done
