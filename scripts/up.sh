#!/usr/bin/env bash
# Sobe o cluster local de forma idempotente: rodar duas vezes não muda nada.
set -euo pipefail
cd "$(dirname "$0")/.."
source platform/versions.env
scripts/tools.sh
export PATH="$PWD/.bin:$PATH"
CTX=kind-platformops
# Perfis (docs/architecture.md, Q3): o default cabe em Docker com ~12 GB; full acrescenta o ShopFlow.
PROFILE=${PROFILE:-default}
case "$PROFILE" in
  # Medido na Fase 6: com Argo, Kyverno, Rollouts e observabilidade, o TenantHub (3 JVMs + dados) levava a VM do
  # Docker (12 GB) a swap e iowait de 25%. Default = InstaPay + FraudGuard; full exige ~14 GB para o Docker.
  default) PROJECTS="instapay fraudguard" ;;
  full)    PROJECTS="instapay fraudguard tenanthub" ;;   # + shopflow quando o chart existir
  *) echo "PROFILE inválido: $PROFILE (default|full)" >&2; exit 1 ;;
esac
# Fonte Git do Argo: o próprio clone, montado nos nós em /platformops (cluster/kind-config.yaml). Commit local = deploy.
GITOPS_REPO=${GITOPS_REPO:-file:///platformops}
k() { kubectl --context "$CTX" "$@"; }
step() { printf '\n==> %s\n' "$*"; }

step "registry local (localhost:5001)"
if [[ "$(docker inspect -f '{{.State.Running}}' kind-registry 2>/dev/null)" != true ]]; then
  docker rm -f kind-registry >/dev/null 2>&1 || true
  docker run -d --restart=always -p 127.0.0.1:5001:5000 --network bridge --name kind-registry "$REGISTRY_IMAGE" >/dev/null
fi

step "cluster kind ($KIND_NODE_IMAGE)"
kind get clusters 2>/dev/null | grep -qx platformops || kind create cluster --config <(sed "s|__REPO__|$PWD|" cluster/kind-config.yaml) --image "$KIND_NODE_IMAGE" --wait 120s
for node in $(kind get nodes --name platformops); do
  # localhost:5001 (nome do host) e kind-registry:5000 (nome dos manifests) apontam para o mesmo registry HTTP.
  for r in localhost:5001 kind-registry:5000; do
    docker exec "$node" sh -c "mkdir -p /etc/containerd/certs.d/$r && printf '[host.\"http://kind-registry:5000\"]\n' > /etc/containerd/certs.d/$r/hosts.toml"
  done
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

step "imagens dos projetos ($PROJECTS) no registry local"
for p in $PROJECTS; do scripts/images.sh "$p" >/dev/null; done
git diff --quiet -- environments/ || echo "AVISO: digests mudaram em environments/: commit + push para o Argo CD aplicar." >&2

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

step "External Secrets $ESO_CHART_VERSION + store da plataforma (namespace secrets-vault)"
helm --kube-context "$CTX" upgrade --install external-secrets external-secrets --repo https://charts.external-secrets.io \
  --version "$ESO_CHART_VERSION" -n external-secrets --create-namespace -f platform/addons/external-secrets/values.yaml --wait --timeout 5m
k apply -f platform/addons/secrets/cluster-secret-store.yaml >/dev/null
# Semeia o "cofre" local uma única vez, com valores aleatórios gerados nesta máquina: nada disso vai para o Git.
seed() {
  local name=$1; shift
  k -n secrets-vault get secret "$name" >/dev/null 2>&1 && return
  k -n secrets-vault create secret generic "$name" $(for kv in "$@"; do printf -- '--from-literal=%s ' "$kv"; done) >/dev/null
}
rnd() { openssl rand -hex 16; }
seed grafana-admin admin-user=admin admin-password="$(rnd)"
seed tenanthub TENANTHUB_KEK="$(openssl rand -base64 32)" CORE_KEK="$(openssl rand -base64 32)" \
  GATEWAY_CLIENT_SECRET="$(rnd)" DEMO_PASSWORD="$(rnd)" DEMO_M2M_SECRET="$(rnd)" \
  APP_DB_USER=tenanthub_app APP_DB_PASSWORD="$(rnd)" S3_ACCESS_KEY="tenanthub-$(openssl rand -hex 4)" S3_SECRET_KEY="$(rnd)"
seed fraudguard ADMIN_TOKEN="$(rnd)"

step "Observabilidade: kube-prometheus-stack $KPS_CHART_VERSION, Loki, Tempo, OTel Collector"
k create namespace observability --dry-run=client -o yaml | k apply -f - >/dev/null
k label namespace observability platformops.io/gateway=true --overwrite >/dev/null
# A senha do Grafana vem do store (ExternalSecret); o Argo CD passa a gerenciar este objeto depois.
k apply -f platform/observability/grafana-admin.yaml >/dev/null
k -n observability wait externalsecret/grafana-admin --for=condition=Ready --timeout=60s >/dev/null
hi() { helm --kube-context "$CTX" upgrade --install "$1" "$2" --version "$3" -n observability -f "platform/addons/$1/values.yaml" --wait --timeout 8m "${@:4}"; }
hi kube-prometheus-stack kube-prometheus-stack "$KPS_CHART_VERSION" --repo https://prometheus-community.github.io/helm-charts
hi loki loki "$LOKI_CHART_VERSION" --repo https://grafana-community.github.io/helm-charts
hi tempo tempo "$TEMPO_CHART_VERSION" --repo https://grafana-community.github.io/helm-charts
hi otel-gateway opentelemetry-collector "$OTEL_COLLECTOR_CHART_VERSION" --repo https://open-telemetry.github.io/opentelemetry-helm-charts --set image.tag="$OTEL_COLLECTOR_IMAGE_TAG"
hi otel-agent opentelemetry-collector "$OTEL_COLLECTOR_CHART_VERSION" --repo https://open-telemetry.github.io/opentelemetry-helm-charts --set image.tag="$OTEL_COLLECTOR_IMAGE_TAG"

# Depois do kube-prometheus-stack: o chart do KEDA cria ServiceMonitors.
step "KEDA $KEDA_CHART_VERSION (escala por lag do Kafka)"
helm --kube-context "$CTX" upgrade --install keda keda --repo https://kedacore.github.io/charts \
  --version "$KEDA_CHART_VERSION" -n keda --create-namespace -f platform/addons/keda/values.yaml --wait --timeout 5m

step "Argo Rollouts $ROLLOUTS_CHART_VERSION (canary com plugin Gateway API)"
helm --kube-context "$CTX" upgrade --install argo-rollouts argo-rollouts --repo https://argoproj.github.io/argo-helm \
  --version "$ROLLOUTS_CHART_VERSION" -n argo-rollouts --create-namespace -f platform/addons/argo-rollouts/values.yaml --wait --timeout 5m

step "Kyverno $KYVERNO_CHART_VERSION (admissão: assinatura, non-root, limits)"
helm --kube-context "$CTX" upgrade --install kyverno kyverno --repo https://kyverno.github.io/kyverno/ \
  --version "$KYVERNO_CHART_VERSION" -n kyverno --create-namespace -f platform/addons/kyverno/values.yaml --wait --timeout 8m
# Chave pública da máquina (a privada nunca sai de .certs/): a política no Git é a mesma para qualquer máquina.
k -n kyverno create configmap cosign-public-key --from-file=cosign.pub=.certs/cosign.pub --dry-run=client -o yaml | k apply -f - >/dev/null

step "CA local, Gateway e redirect HTTP→HTTPS"
k apply -f platform/addons/edge/ca.yaml
k -n cert-manager wait certificate/platformops-root-ca --for=condition=Ready --timeout=120s
k apply -f platform/addons/edge/gateway.yaml
k apply -f platform/addons/edge/observability-routes.yaml
k -n envoy-gateway-system wait gateway/platform --for=condition=Programmed --timeout=180s
k -n envoy-gateway-system wait certificate/platform-gateway-tls --for=condition=Ready --timeout=120s

step "Argo CD $ARGOCD_CHART_VERSION + app-of-apps ($GITOPS_REPO)"
k create namespace argocd --dry-run=client -o yaml | k apply -f - >/dev/null
k label namespace argocd platformops.io/gateway=true --overwrite >/dev/null
helm --kube-context "$CTX" upgrade --install argocd argo-cd --repo https://argoproj.github.io/argo-helm \
  --version "$ARGOCD_CHART_VERSION" -n argocd -f platform/addons/argo-cd/values.yaml --wait --timeout 8m
k apply -f platform/addons/edge/platform-routes.yaml >/dev/null
sed "s|file:///platformops|$GITOPS_REPO|" environments/bootstrap/root.yaml | k apply -f - >/dev/null
if [[ "$PROFILE" == full ]]; then sed "s|file:///platformops|$GITOPS_REPO|" environments/argocd/profiles/full.yaml | k apply -f - >/dev/null
else k -n argocd delete applicationset apps-full --ignore-not-found >/dev/null; fi
scripts/wait-apps.sh

mkdir -p .certs
k -n cert-manager get secret platformops-root-ca -o jsonpath='{.data.ca\.crt}' | base64 -d > .certs/platformops-ca.crt
step "pronto: CA em .certs/platformops-ca.crt; hosts em https://*.platformops.localhost"
