#!/usr/bin/env bash
# Fase 6: o admission do Kyverno no cluster real (dry-run no servidor: passa pelos webhooks, não cria nada).
# Mesma imagem base em 4 variações; só a assinada e conforme entra.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$PWD/.bin:$PATH"
k() { kubectl --context kind-platformops "$@"; }
ns=${NS:-instapay}
docker pull -q busybox:1.37 >/dev/null
push() { docker tag busybox:1.37 "localhost:5001/$ns/$1:demo" && docker push -q "localhost:5001/$ns/$1:demo" >/dev/null
  curl -sfI -H 'Accept: application/vnd.oci.image.index.v1+json' -H 'Accept: application/vnd.docker.distribution.manifest.v2+json' -H 'Accept: application/vnd.oci.image.manifest.v1+json' \
    "http://localhost:5001/v2/$ns/$1/manifests/demo" | tr -d '\r' | awk -F': ' 'tolower($1)=="docker-content-digest"{print $2}'; }
signed=$(push admission-signed); unsigned=$(push admission-unsigned)
scripts/sign.sh "localhost:5001/$ns/admission-signed@$signed" >/dev/null
pod() { # nome imagem securityContext resources
  cat <<YAML
apiVersion: v1
kind: Pod
metadata: { name: $1, namespace: $ns }
spec:
  securityContext: $3
  containers:
    - name: c
      image: $2
      command: [sleep, "60"]
      securityContext: { allowPrivilegeEscalation: false }
      resources: $4
YAML
}
NONROOT='{ runAsNonRoot: true, runAsUser: 65532 }'; LIMITS='{ requests: { cpu: 10m, memory: 16Mi }, limits: { cpu: 50m, memory: 32Mi } }'
try() { local name=$1 expect=$2; shift 2
  out=$(pod "$name" "$@" | k apply --dry-run=server -f - 2>&1) && got=ADMITIDO || got=NEGADO
  # Negação só conta se veio de uma política (falha de webhook também nega, pelo failurePolicy Fail, mas não prova nada).
  [[ "$got" == NEGADO && "$out" != *"denied the request: Policy"* ]] && got="ERRO($(echo "$out" | cut -c1-80))"
  msg=$(echo "$out" | sed -n 's/.*denied the request: //p' | cut -c1-140)
  printf '%-22s esperado=%-9s obtido=%-9s %s\n' "$name" "$expect" "$got" "${msg:-}"
  [[ "$got" == "$expect" ]]
}
fail=0
try assinada-conforme ADMITIDO "kind-registry:5000/$ns/admission-signed@$signed" "$NONROOT" "$LIMITS" || fail=1
try nao-assinada NEGADO "kind-registry:5000/$ns/admission-unsigned@$unsigned" "$NONROOT" "$LIMITS" || fail=1
try root NEGADO "kind-registry:5000/$ns/admission-signed@$signed" '{ runAsUser: 0 }' "$LIMITS" || fail=1
try sem-limits NEGADO "kind-registry:5000/$ns/admission-signed@$signed" "$NONROOT" '{ requests: { cpu: 10m, memory: 16Mi } }' || fail=1
try tag-mutavel NEGADO "docker.io/library/busybox:1.37" "$NONROOT" "$LIMITS" || fail=1
[[ $fail == 0 ]] && echo "ADMISSÃO OK: 1 admitido, 4 negados pelo motivo certo"
exit $fail
