#!/usr/bin/env bash
# Renderiza cada chart com os values de cada ambiente e valida:
#  1. schema Kubernetes (kubeconform, CRDs do catálogo datree);
#  2. políticas de admissão de pod (kyverno apply nos controllers via autogen), como o admission veria no cluster.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$PWD/.bin:$PATH" HELM_PLUGINS="$PWD/.bin/helm-plugins"
out=.build/render; mkdir -p "$out"
for d in environments/*/*/values.yaml; do
  e=$(dirname "$d"); env=$(basename "$(dirname "$e")"); p=$(basename "$e")
  helm dependency build "platform/helm/apps/$p" >/dev/null
  # helm template não põe namespace nos objetos; o namespaceSelector das políticas precisa dele.
  helm template "$p" "platform/helm/apps/$p" -n "$p" -f "$d" -f "$e/images.yaml" \
    | awk -v ns="$p" '{print} /^metadata:$/{print "  namespace: " ns}' > "$out/$env-$p.yaml"
  kubeconform -strict -summary \
    -schema-location default \
    -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json' \
    "$out/$env-$p.yaml" | sed "s|^|$env/$p kubeconform: |"
  # Rollout tem o mesmo pod template de um Deployment, mas o autogen do Kyverno não o conhece: avaliamos como Deployment.
  sed '/^apiVersion: argoproj.io\/v1alpha1$/{N;s/^apiVersion: argoproj.io\/v1alpha1\nkind: Rollout$/apiVersion: apps\/v1\nkind: Deployment/;}' \
    "$out/$env-$p.yaml" > "$out/$env-$p.policy.yaml"
  res=$(kyverno apply platform/policies/pod-security.yaml --resource "$out/$env-$p.policy.yaml" \
    --values-file platform/policies/tests/values-all.yaml 2>&1) || true
  echo "$env/$p kyverno: $(echo "$res" | grep -E '^pass:')"
  echo "$res" | grep -qE '^pass: [1-9][0-9]*, fail: 0,' || { echo "$res" | grep -E 'failed' | head -20; echo "FALHA de política em $env/$p" >&2; exit 1; }
done
