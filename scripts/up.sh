#!/usr/bin/env bash
# Sobe o cluster local de forma idempotente: rodar duas vezes não muda nada.
set -euo pipefail
cd "$(dirname "$0")/.."
source platform/versions.env
scripts/tools.sh
export PATH="$PWD/.bin:$PATH"
CTX=kind-platformops
k() { kubectl --context "$CTX" "$@"; }
step() { printf '\n==> %s\n' "$*"; }

step "registry local (localhost:5001)"
if [[ "$(docker inspect -f '{{.State.Running}}' kind-registry 2>/dev/null)" != true ]]; then
  docker rm -f kind-registry >/dev/null 2>&1 || true
  docker run -d --restart=always -p 127.0.0.1:5001:5000 --network bridge --name kind-registry "$REGISTRY_IMAGE" >/dev/null
fi

step "cluster kind ($KIND_NODE_IMAGE)"
kind get clusters 2>/dev/null | grep -qx platformops || kind create cluster --config cluster/kind-config.yaml --image "$KIND_NODE_IMAGE" --wait 120s
for node in $(kind get nodes --name platformops); do
  docker exec "$node" sh -c 'mkdir -p /etc/containerd/certs.d/localhost:5001 && printf "[host.\"http://kind-registry:5000\"]\n" > /etc/containerd/certs.d/localhost:5001/hosts.toml'
done
[[ "$(docker inspect -f '{{json .NetworkSettings.Networks.kind}}' kind-registry)" != null ]] || docker network connect kind kind-registry
k apply -f - >/dev/null <<YAML
apiVersion: v1
kind: ConfigMap
metadata: { name: local-registry-hosting, namespace: kube-public }
data:
  localRegistryHosting.v1: |
    host: "localhost:5001"
YAML

step "Envoy Gateway $ENVOY_GATEWAY_VERSION (Gateway API)"
helm --kube-context "$CTX" upgrade --install envoy-gateway oci://docker.io/envoyproxy/gateway-helm \
  --version "$ENVOY_GATEWAY_VERSION" -n envoy-gateway-system --create-namespace -f platform/addons/envoy-gateway/values.yaml --wait --timeout 5m

# cert-manager com enableGatewayAPI não sobe sem os CRDs da Gateway API, que vêm com o Envoy Gateway: a ordem importa.
step "cert-manager $CERT_MANAGER_VERSION"
helm --kube-context "$CTX" upgrade --install cert-manager oci://quay.io/jetstack/charts/cert-manager \
  --version "$CERT_MANAGER_VERSION" -n cert-manager --create-namespace -f platform/addons/cert-manager/values.yaml --wait --timeout 5m

step "metrics-server (HPA por CPU)"
helm --kube-context "$CTX" upgrade --install metrics-server metrics-server --repo https://kubernetes-sigs.github.io/metrics-server/ \
  --version "$METRICS_SERVER_CHART_VERSION" -n kube-system -f platform/addons/metrics-server/values.yaml --wait --timeout 5m

step "CloudNativePG (operador; os clusters Postgres vêm nos charts dos projetos)"
helm --kube-context "$CTX" upgrade --install cnpg cloudnative-pg --repo https://cloudnative-pg.github.io/charts \
  --version "$CNPG_CHART_VERSION" -n cnpg-system --create-namespace -f platform/addons/cnpg/values.yaml --wait --timeout 5m

step "Kafka KRaft compartilhado (namespace data)"
sed 's|${KAFKA_IMAGE}|'"$KAFKA_IMAGE"'|' platform/addons/kafka/kafka.yaml | k apply -f -
k -n data rollout status statefulset/kafka --timeout=180s

step "Observabilidade: kube-prometheus-stack $KPS_CHART_VERSION, Loki, Tempo, OTel Collector"
k create namespace observability --dry-run=client -o yaml | k apply -f - >/dev/null
k label namespace observability platformops.io/gateway=true --overwrite >/dev/null
# shortcut: senha do Grafana gerada localmente e guardada só no cluster; vira ExternalSecret na Fase 5.
k -n observability get secret grafana-admin >/dev/null 2>&1 || k -n observability create secret generic grafana-admin \
  --from-literal=admin-user=admin --from-literal=admin-password="$(openssl rand -base64 18)" >/dev/null
hi() { helm --kube-context "$CTX" upgrade --install "$1" "$2" --version "$3" -n observability -f "platform/addons/$1/values.yaml" --wait --timeout 8m "${@:4}"; }
hi kube-prometheus-stack kube-prometheus-stack "$KPS_CHART_VERSION" --repo https://prometheus-community.github.io/helm-charts
hi loki loki "$LOKI_CHART_VERSION" --repo https://grafana-community.github.io/helm-charts
hi tempo tempo "$TEMPO_CHART_VERSION" --repo https://grafana-community.github.io/helm-charts
hi otel-gateway opentelemetry-collector "$OTEL_COLLECTOR_CHART_VERSION" --repo https://open-telemetry.github.io/opentelemetry-helm-charts --set image.tag="$OTEL_COLLECTOR_IMAGE_TAG"
hi otel-agent opentelemetry-collector "$OTEL_COLLECTOR_CHART_VERSION" --repo https://open-telemetry.github.io/opentelemetry-helm-charts --set image.tag="$OTEL_COLLECTOR_IMAGE_TAG"
k apply -k platform/observability >/dev/null

step "CA local, Gateway e redirect HTTP→HTTPS"
k apply -f platform/addons/edge/ca.yaml
k -n cert-manager wait certificate/platformops-root-ca --for=condition=Ready --timeout=120s
k apply -f platform/addons/edge/gateway.yaml
k apply -f platform/addons/edge/observability-routes.yaml
k -n envoy-gateway-system wait gateway/platform --for=condition=Programmed --timeout=180s
k -n envoy-gateway-system wait certificate/platform-gateway-tls --for=condition=Ready --timeout=120s

mkdir -p .certs
k -n cert-manager get secret platformops-root-ca -o jsonpath='{.data.ca\.crt}' | base64 -d > .certs/platformops-ca.crt
step "pronto: CA em .certs/platformops-ca.crt; hosts em https://*.platformops.localhost"
