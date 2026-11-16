#!/usr/bin/env bash
# Game day (experimento 03): Kafka compartilhado fora por 3 min, com carga nos dois projetos e transferências
# interbancárias em voo. Registra a linha do tempo para o postmortem.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$PWD/.bin:$PATH"
k() { kubectl --context kind-platformops "$@"; }
CA=.certs/platformops-ca.crt
q() { python3 -c 'import sys,urllib.parse; print(urllib.parse.quote(sys.argv[1]))' "$1"; }
promq() { k get --raw "/api/v1/namespaces/observability/services/kps-prometheus:9090/proxy/api/v1/query?query=$(q "$1")" 2>/dev/null \
  | python3 -c 'import json,sys; r=json.load(sys.stdin)["data"]["result"]; print(round(float(r[0]["value"][1]),3) if r else "-")' 2>/dev/null || echo "-"; }
api=https://payment.platformops.localhost/api/v1
post() { curl -sS --cacert "$CA" -m 20 -H 'Content-Type: application/json' -H "Idempotency-Key: $(uuidgen)" "$@"; }
a=$(post "$api/accounts" -d '{"holderName":"GD A","holderCpf":"529.982.247-25"}' | python3 -c 'import json,sys; print(json.load(sys.stdin)["id"])')
post "$api/accounts/$a/deposits" -d '{"amount":"1000.00"}' >/dev/null
k6 run --insecure-skip-tls-verify --quiet -e RATE=40 -e DURATION=9m loadtest/k6/fraud-decisions.js > .build/gameday-k6.txt 2>&1 & K6=$!
trap 'kill $K6 2>/dev/null || true; k delete -f platform/chaos/03-kafka-outage.yaml --ignore-not-found >/dev/null 2>&1 || true' EXIT
inter() { post "$api/transfers" -d "{\"debtorAccountId\":\"$a\",\"creditor\":{\"ispb\":\"00000002\",\"accountId\":\"$(uuidgen | tr A-Z a-z)\"},\"amount\":\"1.00\"}" 2>/dev/null \
  | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get("id","?"), d.get("status","?"))' 2>/dev/null || echo "falhou"; }
st() { curl -sS --cacert "$CA" -m 20 "$api/transfers/$1" 2>/dev/null | python3 -c 'import json,sys; print(json.load(sys.stdin).get("status","?"))' 2>/dev/null || echo "?"; }
line() { printf '%s  %-9s fraud_erro=%s fraud_p99=%ss spool_bytes=%s kafka_publish_fail/min=%s alertas_page=%s\n' "$(date +%T)" "$1" \
  "$(promq '(sum(rate(http_server_requests_seconds_count{namespace="fraudguard",job="decision-service",status=~"5.."}[1m])) or vector(0)) / sum(rate(http_server_requests_seconds_count{namespace="fraudguard",job="decision-service"}[1m]))')" \
  "$(promq 'histogram_quantile(0.99, sum by (le) (rate(http_server_requests_seconds_bucket{namespace="fraudguard",job="decision-service",uri!~"/actuator.*"}[1m])))')" \
  "$(promq 'sum(fraudguard_spool_bytes)')" "$(promq 'sum(increase(fraudguard_kafka_publish_total{result!="ok"}[1m]))')" \
  "$(k get --raw '/api/v1/namespaces/observability/services/kps-alertmanager:9093/proxy/api/v2/alerts?filter=severity%3D%22critical%22' 2>/dev/null | python3 -c 'import json,sys; print(",".join(sorted({a["labels"]["alertname"] for a in json.load(sys.stdin)})) or "nenhum")' 2>/dev/null)"; }
for _ in 1 2 3; do sleep 20; line antes; done
t1=$(inter); echo "$(date +%T)  transferência interbancária antes do caos: $t1"
k apply -f platform/chaos/03-kafka-outage.yaml >/dev/null; echo "$(date +%T)  >>> Kafka fora (pod-failure 3m)"
sleep 20; t2=$(inter); echo "$(date +%T)  transferência interbancária DURANTE o caos: $t2"
for _ in $(seq 1 8); do sleep 20; line durante; done
k delete -f platform/chaos/03-kafka-outage.yaml --ignore-not-found >/dev/null; echo "$(date +%T)  <<< caos removido"
for _ in $(seq 1 9); do sleep 20; line depois; echo "             transferência do meio do caos (${t2%% *}): $(st "${t2%% *}")"; done
wait $K6 || true
grep -E 'http_req_failed|http_req_duration' .build/gameday-k6.txt
