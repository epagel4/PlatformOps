#!/usr/bin/env bash
# Supply chain local de uma imagem (por digest): SBOM (Syft, SPDX) → scan (Trivy) → assinatura e atestação do SBOM (Cosign).
# Assinatura offline com a chave da máquina (.certs/cosign.key) sem Rekor (tlog desligado): nada sai para serviços públicos.
# Uso: scripts/sign.sh localhost:5001/<repo>@sha256:...
set -euo pipefail
cd "$(dirname "$0")/.."
BIN=$PWD/.bin; img=${1:?uso: sign.sh <imagem@digest>}
[[ "$img" == *@sha256:* ]] || { echo "assine sempre por digest: $img" >&2; exit 1; }
export COSIGN_PASSWORD=${COSIGN_PASSWORD:-}
[[ -f .certs/cosign.key ]] || { mkdir -p .certs; "$BIN/cosign" generate-key-pair --output-key-prefix .certs/cosign >/dev/null; }
reg=(--allow-http-registry --allow-insecure-registry)
repo=${img%@*}; dig=${img#*@}
tagged() { curl -sf "http://${repo%%/*}/v2/${repo#*/}/manifests/${dig/:/-}.$1" -H 'Accept: application/vnd.oci.image.manifest.v1+json' >/dev/null; }
if tagged sig && tagged att &&
   "$BIN/cosign" verify --key .certs/cosign.pub --insecure-ignore-tlog "${reg[@]}" "$img" >/dev/null 2>&1 &&
   "$BIN/cosign" verify-attestation --type spdxjson --key .certs/cosign.pub --insecure-ignore-tlog "${reg[@]}" "$img" >/dev/null 2>&1; then
  echo "    assinatura e SBOM já presentes"; exit 0
fi
out=.build/sbom/$(echo "${img#*/}" | tr '/@:' '___').spdx.json; mkdir -p "$(dirname "$out")"
SYFT_REGISTRY_INSECURE_USE_HTTP=true "$BIN/syft" -q "registry:$img" -o "spdx-json=$out"
# Gate: falha em CRITICAL/HIGH com correção disponível. Sem correção, o achado fica no relatório e no SBOM.
project=$(echo "${img#*/}" | cut -d/ -f1); ign=platform/supply-chain/exceptions/$project.trivyignore.yaml
"$BIN/trivy" sbom --quiet --severity CRITICAL,HIGH --ignore-unfixed --exit-code 1 ${ign:+$( [[ -f $ign ]] && echo --ignorefile "$ign")} "$out"
# Formato legado (.sig/.att por tag): o Kyverno 1.20 não acha o bundle novo do cosign v3 num registry sem a API de
# referrers do OCI 1.1 (registry:3). Sem Rekor: assinatura offline da chave da máquina (ADR-0006).
cfg=(--key .certs/cosign.key --new-bundle-format=false --use-signing-config=false --tlog-upload=false --yes "${reg[@]}")
"$BIN/cosign" sign "${cfg[@]}" "$img" >/dev/null 2>&1
"$BIN/cosign" attest "${cfg[@]}" --type spdxjson --predicate "$out" "$img" >/dev/null 2>&1
echo "    SBOM $(python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1]))["packages"]))' "$out") pacotes, Trivy sem HIGH/CRITICAL corrigível, assinada + SBOM atestado"
