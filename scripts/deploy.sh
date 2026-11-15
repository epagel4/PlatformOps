#!/usr/bin/env bash
# Deploy de um projeto via Helm. Provisório: a partir da Fase 5 quem aplica é o Argo CD.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$PWD/.bin:$PATH"
project=${1:?uso: deploy.sh <projeto> [ambiente]} env=${2:-dev}
CTX=kind-platformops
kubectl --context "$CTX" create namespace "$project" --dry-run=client -o yaml | kubectl --context "$CTX" apply -f - >/dev/null
kubectl --context "$CTX" label namespace "$project" platformops.io/gateway=true --overwrite >/dev/null
helm dependency build "platform/helm/apps/$project" >/dev/null
helm --kube-context "$CTX" upgrade --install "$project" "platform/helm/apps/$project" -n "$project" \
  -f "environments/$env/$project.yaml" -f ".build/$project.images.yaml" --wait --timeout 10m
