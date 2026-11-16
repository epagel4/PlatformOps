#!/usr/bin/env bash
# Fase 7: release ruim do payment-service (assinada, com SBOM: passa no Kyverno) entra por GitOps,
# o Argo Rollouts manda 10% do tráfego para ela, a análise vê erro/p99 fora do limite e faz rollback sozinho.
# Grava quadros em .build/canary/frames (viram docs/img/canary-rollback.gif via scripts/frames-to-gif.mjs).
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$PWD/.bin:$PATH"
k() { kubectl --context kind-platformops "$@"; }
FAULTY_SRC=${FAULTY_SRC:?aponte FAULTY_SRC para um worktree do instapay com a regressão (ver docs/deploy-strategy.md)}
out=.build/canary; rm -rf "$out"; mkdir -p "$out/frames"
images=environments/dev/instapay/images.yaml

echo "==> build + assinatura da release ruim (a cadeia de suprimentos não sabe que ela é ruim)"
source platform/versions.env; export JIB_VERSION JIB_BASE_IMAGE
tag="faulty-$(git -C "$FAULTY_SRC" rev-parse --short=8 HEAD)"
ROOT=$PWD
(cd "$FAULTY_SRC" && ./gradlew -q --no-configuration-cache -I "$ROOT/platform/build/jib.init.gradle" \
   :payment-service:payment-adapters:jib -Djib.to.image="localhost:5001/instapay/payment-service:$tag" \
   -Djib.allowInsecureRegistries=true -Djib.console=plain)
digest=$(cat "$FAULTY_SRC/payment-service/payment-adapters/build/jib-image.digest")
scripts/sign.sh "localhost:5001/instapay/payment-service@$digest"

echo "==> carga constante (30 transferências/s) durante a demo"
k6 run --insecure-skip-tls-verify --quiet -e RATE=30 -e DURATION=12m loadtest/k6/payment-calibration.js > "$out/k6.txt" 2>&1 &
K6=$!; trap 'kill $K6 2>/dev/null || true' EXIT
sleep 45   # a stable acumula amostras antes da troca

echo "==> commit da release ruim em environments/dev (o Argo CD sincroniza em até 60 s)"
stable=$(python3 -c 'import re;print(re.search(r"payment-service:\n    image: \{ tag: \"[^\"]+\", digest: \"([^\"]+)",open("'$images'").read()).group(1))')
python3 - "$images" "$tag" "$digest" <<'PY'
import re,sys; p,tag,d=sys.argv[1:]; s=open(p).read()
s=re.sub(r'(payment-service:\n    image: \{ tag: ")[^"]+(", digest: ")[^"]+', lambda m: m.group(1)+tag+m.group(2)+d, s); open(p,'w').write(s)
PY
git add "$images"; git commit -qm "dev(instapay): payment-service $tag (release com regressão, demo de canary)"
release_commit=$(git rev-parse --short HEAD)

echo "==> esperando o Argo CD aplicar o commit no Rollout"
until k -n instapay get rollout payment-service -o jsonpath='{.spec.template.spec.containers[0].image}' | grep -q "$digest"; do sleep 5; done
start=$(date +%s); i=0; result=""
while (( $(date +%s) - start < 600 )); do
  t=$(( $(date +%s) - start ))
  st=$(kubectl-argo-rollouts --context kind-platformops -n instapay get rollout payment-service --no-color 2>/dev/null | head -32 || true)
  w=$(k -n instapay get httproute payment-service -o jsonpath='{range .spec.rules[0].backendRefs[*]}{.name}={.weight} {end}')
  ar=$(k -n instapay get analysisrun --sort-by=.metadata.creationTimestamp -o jsonpath='{range .items[-1:]}{.metadata.name} {.status.phase} {range .status.metricResults[*]}[{.name}: {.phase} ok={.successful} falhas={.failed} último={.measurements[-1:].value}] {end}{end}' 2>/dev/null || true)
  printf -- '$ t=%ss  commit %s (release ruim)\n\nHTTPRoute: %s\nAnalysisRun: %s\n\n%s\n' "$t" "$release_commit" "$w" "$ar" "$st" > "$out/frames/$(printf %04d $i).txt"
  i=$((i+1))
  phase=$(k -n instapay get rollout payment-service -o jsonpath='{.status.phase}')
  echo "t=${t}s phase=$phase pesos: $w"
  if [[ "$phase" == Degraded ]] && k -n instapay get rollout payment-service -o jsonpath='{.status.abort}' | grep -q true; then
    result="ABORT automático em t=${t}s"; break
  fi
  # Promovida = a revisão nova virou a stable (não basta phase Healthy: o HPA também gera Progressing/Healthy).
  if [[ "$phase" == Healthy && "$(k -n instapay get rollout payment-service -o jsonpath='{.status.stableRS}')" == "$(k -n instapay get rollout payment-service -o jsonpath='{.status.currentPodHash}')" ]] \
     && k -n instapay get rs -l rollouts-pod-template-hash="$(k -n instapay get rollout payment-service -o jsonpath='{.status.stableRS}')" -o jsonpath='{.items[0].spec.template.spec.containers[0].image}' | grep -q "$digest"; then
    result="PROMOVIDA (a análise não pegou a regressão)"; break; fi
  sleep 5
done
for _ in 1 2 3 4 5 6; do   # quadros finais: tráfego de volta 100% na stable
  w=$(k -n instapay get httproute payment-service -o jsonpath='{range .spec.rules[0].backendRefs[*]}{.name}={.weight} {end}')
  st=$(kubectl-argo-rollouts --context kind-platformops -n instapay get rollout payment-service --no-color 2>/dev/null | head -32 || true)
  printf -- '$ %s\n\nHTTPRoute: %s\n\n%s\n' "$result" "$w" "$st" > "$out/frames/$(printf %04d $i).txt"; i=$((i+1)); sleep 5
done
echo "==> resultado: $result"
k -n instapay get analysisrun -o wide | tail -3
echo "==> git revert: o Git volta a descrever a versão que de fato está rodando (stable $stable)"
git revert --no-edit HEAD >/dev/null; git log --oneline -2
kill $K6 2>/dev/null || true; wait $K6 2>/dev/null || true
grep -E 'http_req_failed|http_reqs ' "$out/k6.txt" || true
[[ "$result" == ABORT* ]]
