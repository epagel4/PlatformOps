#!/usr/bin/env bash
# Prova ponta a ponta dos 3 projetos pelo Gateway (HTTPS, CA local) e do tracing de cada um no Tempo.
set -euo pipefail
cd "$(dirname "$0")/.."
k() { kubectl --context kind-platformops "$@"; }
CA=.certs/platformops-ca.crt
c() { curl -sS --cacert "$CA" -m 60 "$@"; }   # 1ª chamada fria (bcrypt + JIT C1 em dev) passa de 15 s
vault() { k -n secrets-vault get secret "$1" -o jsonpath="{.data.$2}" | base64 -d; }
tempo_services() { # traceparent conhecido → serviços que aparecem no trace
  for _ in $(seq 1 40); do   # até ~2 min: sob carga o otel-gateway retenta a exportação
    s=$(k get --raw "/api/v1/namespaces/observability/services/tempo:3200/proxy/api/traces/$1" 2>/dev/null \
      | python3 -c 'import json,sys; d=json.load(sys.stdin); print(" ".join(sorted({a["value"]["stringValue"] for b in d.get("batches",[]) for a in b["resource"]["attributes"] if a["key"]=="service.name"})))' 2>/dev/null || true)
    [[ -n "$s" ]] && { echo "$s"; return; }; sleep 3
  done; echo "(nenhum)"
}
tid() { openssl rand -hex 16; }

echo "== InstaPay (payment → Kafka → settlement)"
scripts/check-correlation.sh | tail -1

if ! k get namespace tenanthub >/dev/null 2>&1; then echo "== TenantHub: fora do perfil ativo (PROFILE=full), pulado"; else
echo "== TenantHub (client_credentials no auth-server → gateway → core-service)"
T=$(tid)
tok=$(c -u "acme-integration:$(vault tenanthub DEMO_M2M_SECRET)" -d grant_type=client_credentials -d scope=projects:read \
  https://auth.platformops.localhost/oauth2/token | python3 -c 'import json,sys; print(json.load(sys.stdin)["access_token"])')
code=$(c -o /tmp/platformops-th.json -w '%{http_code}' -H "Authorization: Bearer $tok" -H "traceparent: 00-$T-00f067aa0ba902b7-01" \
  https://tenanthub.platformops.localhost/api/projects)
[[ "$code" == 200 ]] || { echo "FALHOU: GET /api/projects = $code"; cat /tmp/platformops-th.json; exit 1; }
echo "OK GET /api/projects = 200 (token JWT de $(python3 -c 'import base64,json,sys; p=sys.argv[1].split(".")[1]; print(json.loads(base64.urlsafe_b64decode(p+"="*(-len(p)%4)))["iss"])' "$tok"))"
echo "OK trace $T: $(tempo_services "$T")"
fi

echo "== FraudGuard (decisão síncrona, evento no Kafka para o stream-processor)"
T=$(tid)
r=$(c -H 'Content-Type: application/json' -H "traceparent: 00-$T-00f067aa0ba902b7-01" https://fraud.platformops.localhost/v1/decisions \
  -d "{\"txId\":\"smoke-$T\",\"cardId\":\"c1\",\"customerId\":\"u1\",\"amountMinor\":650000,\"eventTimeMs\":$(date +%s)000,\"channel\":\"ECOMMERCE\",\"deviceId\":\"d1\"}")
echo "$r" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["outcome"] in ("APPROVE","REVIEW","DENY"); print("OK decisão:", d["outcome"], "score", d["score"])'
echo "OK trace $T: $(tempo_services "$T")"
echo "SMOKE APPS OK"
