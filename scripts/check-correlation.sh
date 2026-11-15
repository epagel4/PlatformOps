#!/usr/bin/env bash
# Prova que métrica, log e trace se ligam pelo mesmo traceId (Fase 4).
# Transferência entre instituições: payment (HTTP) → outbox → Kafka → settlement → Kafka → payment.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$PWD/.bin:$PATH"
k() { kubectl --context kind-platformops "$@"; }
svc() { k get --raw "/api/v1/namespaces/observability/services/$1/proxy$2"; }   # proxy do API server, sem port-forward
fail() { echo "FALHOU: $*" >&2; exit 1; }
B=https://payment.platformops.localhost/api/v1
c() { curl -sS -m10 --cacert .certs/platformops-ca.crt -H 'Content-Type: application/json' -H "Idempotency-Key: $(uuidgen)" "$@"; }
j() { python3 -c "import sys,json; d=json.load(sys.stdin); print($1)"; }

TID=$(openssl rand -hex 16)
a=$(c -X POST $B/accounts -d '{"holderName":"Correlação","holderCpf":"529.982.247-25"}' | j 'd["id"]')
c -X POST "$B/accounts/$a/deposits" -d '{"amount":"50.00"}' -o /dev/null
tid=$(c -H "traceparent: 00-$TID-$(openssl rand -hex 8)-01" -X POST $B/transfers \
  -d "{\"debtorAccountId\":\"$a\",\"creditor\":{\"ispb\":\"00000002\",\"accountId\":\"$(uuidgen | tr A-Z a-z)\"},\"amount\":\"10.00\"}" | j 'd["id"]')
echo "transferência $tid, traceId $TID"

for i in $(seq 1 30); do  # batch do collector + ingestão
  spans=$(svc tempo:3200 "/api/traces/$TID" 2>/dev/null | j 'sorted({a["value"]["stringValue"] for b in d.get("batches",d.get("resourceSpans",[])) for a in b["resource"]["attributes"] if a["key"]=="service.name"}), sum(len(s["spans"]) for b in d.get("batches",d.get("resourceSpans",[])) for s in b.get("scopeSpans",[]))' 2>/dev/null) && [[ "$spans" == *payment-service*settlement-service* ]] && break  # cada serviço exporta no seu próprio batch: esperar os dois
  sleep 2
done
[[ "${spans:-}" == *payment-service*settlement-service* ]] || fail "trace incompleto no Tempo: ${spans:-nenhum}"
echo "OK Tempo: serviços e nº de spans = $spans"

q=$(python3 -c 'import urllib.parse,sys; print(urllib.parse.quote(sys.argv[1]))' "{k8s_namespace_name=\"instapay\"} | trace_id=\"$TID\"")
for i in $(seq 1 30); do
  lines=$(svc loki:3100 "/loki/api/v1/query_range?query=$q&limit=50&since=10m" | j '"\n".join(sorted("%s | %s" % (s["stream"].get("service_name"), json.loads(v[1]).get("message","")[:70]) for s in d["data"]["result"] for v in s["values"]))' 2>/dev/null) && [[ "$lines" == *SETTLED* && "$lines" == *COMPLETED* ]] && break
  sleep 2
done
[[ "${lines:-}" == *SETTLED* && "${lines:-}" == *COMPLETED* ]] || fail "logs do trace não encontrados no Loki: ${lines:-nenhum}"
echo "OK Loki: logs com trace_id=$TID:"; echo "$lines" | grep -E 'Transfer ' | sed 's/^/    /'

ex=$(svc kps-prometheus:9090 "/api/v1/query_exemplars?query=http_server_requests_seconds_bucket%7Bnamespace%3D%22instapay%22%7D&start=$(( $(date +%s)-600 ))&end=$(date +%s)" \
  | j 'sum(len(s["exemplars"]) for s in d["data"]), sorted({e["labels"].get("trace_id","")[:8] for s in d["data"] for e in s["exemplars"]})[:3]')
[[ "$ex" != 0* ]] || fail "nenhum exemplar com trace_id no Prometheus"
echo "OK Prometheus: exemplars (quantidade, amostra de trace_ids) = $ex"
echo "CORRELAÇÃO OK"
