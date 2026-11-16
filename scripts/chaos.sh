#!/usr/bin/env bash
# Fase 10: roda um experimento do Chaos Mesh com carga e mede o efeito no SLI do serviço alvo.
# Uso: scripts/chaos.sh <01|02|03>   (Chaos Mesh é instalado sob demanda: não faz parte do make up, Q3)
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$PWD/.bin:$PATH"
source platform/versions.env
k() { kubectl --context kind-platformops "$@"; }
q() { python3 -c 'import sys,urllib.parse; print(urllib.parse.quote(sys.argv[1]))' "$1"; }
promq() { k get --raw "/api/v1/namespaces/observability/services/kps-prometheus:9090/proxy/api/v1/query?query=$(q "$1")" 2>/dev/null \
  | python3 -c 'import json,sys; r=json.load(sys.stdin)["data"]["result"]; print(round(float(r[0]["value"][1]),4) if r else "-")' 2>/dev/null || echo "-"; }
exp=${1:?uso: chaos.sh <01|02|03>}; file=$(ls platform/chaos/${exp}-*.yaml); out=.build/chaos/$exp; mkdir -p "$out"

if ! k get crd podchaos.chaos-mesh.org >/dev/null 2>&1; then
  echo "==> instalando Chaos Mesh $CHAOS_MESH_CHART_VERSION"
  helm --kube-context kind-platformops upgrade --install chaos-mesh chaos-mesh --repo https://charts.chaos-mesh.org \
    --version "$CHAOS_MESH_CHART_VERSION" -n chaos-mesh --create-namespace -f platform/addons/chaos-mesh/values.yaml --wait --timeout 8m >/dev/null
fi

case $exp in
  01) ns=instapay svc=payment-service; load=(-e RATE=20 -e DURATION=6m loadtest/k6/payment-calibration.js) ;;
  02) ns=fraudguard svc=decision-service; load=(-e RATE=50 -e DURATION=6m loadtest/k6/fraud-decisions.js) ;;
  03) ns=instapay svc=payment-service; load=(-e RATE=20 -e DURATION=7m loadtest/k6/payment-calibration.js) ;;
esac
sel="namespace=\"$ns\",job=\"$svc\",uri!~\"/actuator.*\""
err="(sum(rate(http_server_requests_seconds_count{$sel,status=~\"5..\"}[1m])) or vector(0)) / sum(rate(http_server_requests_seconds_count{$sel}[1m]))"
p99="histogram_quantile(0.99, sum by (le) (rate(http_server_requests_seconds_bucket{$sel}[1m])))"
sample() { printf '%s  fase=%-8s erro=%s  p99=%ss  pods_prontos=%s\n' "$(date +%T)" "$1" "$(promq "$err")" "$(promq "$p99")" \
  "$(k -n "$ns" get pods -l app.kubernetes.io/name="$svc" -o jsonpath='{range .items[*]}{.status.containerStatuses[0].ready}{" "}{end}' | grep -o true | wc -l | tr -d ' ')"; }

k6 run --insecure-skip-tls-verify --quiet "${load[@]}" > "$out/k6.txt" 2>&1 & K6=$!
trap 'kill $K6 2>/dev/null || true; k delete -f "$file" --ignore-not-found >/dev/null 2>&1 || true' EXIT
echo "==> $file  (alvo: $ns/$svc)"; sed -n '2,6p' "$file" | sed 's/^# /    /'
for _ in 1 2 3 4; do sleep 20; sample antes; done
k apply -f "$file" >/dev/null; echo "$(date +%T)  >>> caos aplicado"
for _ in $(seq 1 9); do sleep 20; sample durante; done
k delete -f "$file" --ignore-not-found >/dev/null; echo "$(date +%T)  <<< caos removido"
for _ in 1 2 3 4 5 6; do sleep 20; sample depois; done
wait $K6 || true
grep -E 'http_req_failed|http_req_duration|http_reqs ' "$out/k6.txt" || true
