#!/usr/bin/env bash
# Prova ponta a ponta da Fase 2: imagem vinda do registry local, rota no Gateway, TLS da CA local e redirect HTTP→HTTPS.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$PWD/.bin:$PATH"
k() { kubectl --context kind-platformops "$@"; }
HOST=smoke.platformops.localhost
IMG=registry.k8s.io/e2e-test-images/agnhost:2.56
trap 'k delete namespace smoke --ignore-not-found --wait=false >/dev/null' EXIT
fail() { echo "FALHOU: $*" >&2; exit 1; }

docker pull -q "$IMG" >/dev/null
docker tag "$IMG" localhost:5001/agnhost:smoke
docker push -q localhost:5001/agnhost:smoke >/dev/null

k apply -f - >/dev/null <<YAML
apiVersion: v1
kind: Namespace
metadata: { name: smoke, labels: { platformops.io/gateway: "true" } }
---
apiVersion: apps/v1
kind: Deployment
metadata: { name: echo, namespace: smoke }
spec:
  selector: { matchLabels: { app: echo } }
  template:
    metadata: { labels: { app: echo } }
    spec:
      securityContext: { runAsNonRoot: true, runAsUser: 65534, seccompProfile: { type: RuntimeDefault } }
      containers:
        - name: echo
          image: localhost:5001/agnhost:smoke
          args: [netexec, --http-port=8080]
          securityContext: { allowPrivilegeEscalation: false, readOnlyRootFilesystem: true, capabilities: { drop: [ALL] } }
          resources: { requests: { cpu: 10m, memory: 16Mi }, limits: { memory: 32Mi } }
---
apiVersion: v1
kind: Service
metadata: { name: echo, namespace: smoke }
spec: { selector: { app: echo }, ports: [{ port: 80, targetPort: 8080 }] }
---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata: { name: echo, namespace: smoke }
spec:
  parentRefs: [{ name: platform, namespace: envoy-gateway-system, sectionName: https }]
  hostnames: [$HOST]
  rules: [{ backendRefs: [{ name: echo, port: 80 }] }]
YAML
k -n smoke rollout status deploy/echo --timeout=120s
k -n smoke wait httproute/echo --for=jsonpath='{.status.parents[0].conditions[?(@.type=="Accepted")].status}'=True --timeout=60s

pod=$(k -n smoke get pod -l app=echo -o jsonpath='{.items[0].metadata.name}')
for i in $(seq 1 20); do  # o Envoy leva alguns segundos para receber a rota
  body=$(curl -sS -m5 --cacert .certs/platformops-ca.crt "https://$HOST/hostname" 2>/dev/null) && [[ "$body" == "$pod" ]] && break
  sleep 1
done
[[ "${body:-}" == "$pod" ]] || fail "HTTPS não chegou ao pod (resposta: ${body:-vazia})"
echo "OK https://$HOST/hostname -> $body (TLS validado pela CA local)"

code=$(curl -sS -m5 -o /dev/null -w '%{http_code} %{redirect_url}' "http://$HOST/hostname")
[[ "$code" == "301 https://$HOST/hostname" ]] || fail "redirect esperado, veio: $code"
echo "OK http -> $code"

issuer=$(curl -sS -m5 -v --cacert .certs/platformops-ca.crt "https://$HOST/" -o /dev/null 2>&1 | grep -m1 'issuer:' | sed 's/^.*issuer: //')
echo "OK certificado emitido por: $issuer"

code=$(curl -sS -m5 -o /dev/null -w '%{http_code}' --cacert .certs/platformops-ca.crt "https://naoexiste.platformops.localhost/")
[[ "$code" == 404 ]] || fail "host sem rota deveria dar 404, veio $code"
echo "OK host sem rota -> 404"
echo "SMOKE OK"
