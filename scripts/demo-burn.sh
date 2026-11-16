#!/usr/bin/env bash
# Fase 8: k6 acima da capacidade → burn rate do SLO de latência do payment-service → alerta page com runbook.
# Imprime a linha do tempo: burn rates 5m/1h a cada 30 s e o primeiro alerta que disparar (com runbook_url).
set -euo pipefail
cd "$(dirname "$0")/.."
k() { kubectl --context kind-platformops "$@"; }
q() { python3 -c 'import sys,urllib.parse; print(urllib.parse.quote(sys.argv[1]))' "$1"; }
promq() { k get --raw "/api/v1/namespaces/observability/services/kps-prometheus:9090/proxy/api/v1/query?query=$(q "$1")"; }
log=.build/demo-burn; mkdir -p "$log"
k6 run --insecure-skip-tls-verify --quiet loadtest/k6/slo-burn.js > "$log/k6.txt" 2>&1 &
K6=$!; trap 'kill $K6 2>/dev/null || true' EXIT
start=$(date +%s); fired=""
while kill -0 $K6 2>/dev/null; do
  t=$(( $(date +%s) - start ))
  promq 'slo:sli_error:ratio_rate5m{sloth_id="payment-service-latency"} / 0.01' > "$log/b5m.json" || true
  promq 'slo:sli_error:ratio_rate1h{sloth_id="payment-service-latency"} / 0.01' > "$log/b1h.json" || true
  b5=$(python3 -c 'import json; r=json.load(open(".build/demo-burn/b5m.json"))["data"]["result"]; print(round(float(r[0]["value"][1]),1) if r else "-")' 2>/dev/null || echo -)
  b1=$(python3 -c 'import json; r=json.load(open(".build/demo-burn/b1h.json"))["data"]["result"]; print(round(float(r[0]["value"][1]),1) if r else "-")' 2>/dev/null || echo -)
  a=$(k get --raw "/api/v1/namespaces/observability/services/kps-alertmanager:9093/proxy/api/v2/alerts?filter=alertname%3D~%22PaymentService.%2A%22" 2>/dev/null \
      | python3 -c 'import json,sys; print(" | ".join(sorted({x["labels"]["alertname"]+"("+x["labels"].get("severity","")+") runbook="+x["annotations"].get("runbook_url","") for x in json.load(sys.stdin)})))' 2>/dev/null || true)
  printf 't=%4ss  burn latência 5m=%sx 1h=%sx  alertas: %s\n' "$t" "$b5" "$b1" "${a:-nenhum}"
  # O que vale é o page (critical) disparar DURANTE a carga; warnings podem vir de antes (ex.: demo do canary).
  [[ "$a" == *"(critical)"* && -z "$fired" ]] && fired="t=${t}s: $a"
  sleep 30
done
wait $K6 || true
grep -E 'http_req_duration|http_reqs|checks' "$log/k6.txt" || true
[[ -n "$fired" ]] && echo "ALERTA PAGE (critical) DISPAROU em $fired" || { echo "nenhum alerta critical disparou" >&2; exit 1; }
