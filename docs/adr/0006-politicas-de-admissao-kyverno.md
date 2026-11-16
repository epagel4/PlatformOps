# ADR-0006: Políticas de admissão com Kyverno (CEL)

- Status: Aceito
- Data: 2026-11-15

## Contexto

O enunciado exige bloquear imagens não assinadas, containers root e pods sem limits. As opções eram Kyverno e Gatekeeper.

A verificação de assinatura decidiu a escolha. O Kyverno verifica Cosign (chave e keyless) e atestações in-toto nativamente. O Gatekeeper precisaria de um provider externo (ratify ou cosign-gatekeeper-provider).

Verificado na Fase 6: o **Kyverno 1.20 removeu a execução de `ClusterPolicy`** (`kyverno.io/v1`). A API ainda aceita leitura, mas recusa criar ou atualizar esse tipo. Só executam as políticas CEL de `policies.kyverno.io/v1`.

## Decisão

1. Usar o **Kyverno 1.20** com políticas CEL, em `platform/policies/`, aplicadas pelo Argo CD (`platform-policies`, wave -1, antes dos apps).
2. **Escopo:** namespaces com o label `platformops.io/project=true`, que o ApplicationSet põe em todo namespace de projeto. Os namespaces da plataforma ficam fora: os operadores têm o próprio ciclo de atualização, e a política de lá seria outra.
3. **Políticas** (todas `validationActions: [Deny]`):

   | Política | Tipo | Regra |
   |---|---|---|
   | `require-requests-limits` | ValidatingPolicy | requests e limits de cpu e memória em todo container, inclusive init |
   | `disallow-root` | ValidatingPolicy | `runAsNonRoot: true`, `runAsUser != 0`, `allowPrivilegeEscalation: false` |
   | `allowed-registries` | ValidatingPolicy | só `kind-registry:5000/*` e `ghcr.io/epagel4/*` por digest, mais dependências pinadas (valkey, seaweedfs, imagens do CNPG) |
   | `verify-images-local` | ImageValidatingPolicy | `kind-registry:5000/*` assinada pela chave da máquina **e** com SBOM SPDX atestado pela mesma chave |
   | `verify-images-ci` | ImageValidatingPolicy | `ghcr.io/epagel4/*` assinada keyless pelo workflow `images.yml@refs/heads/main` (issuer do GitHub Actions) e com SBOM atestado |

4. **Autogen** para Deployment, StatefulSet, DaemonSet, Job e CronJob. O erro aparece no `kubectl apply`/sync do Argo do controller, não só no pod que o ReplicaSet tentaria criar depois.
5. **Chave pública fora do Git**, no ConfigMap `kyverno/cosign-public-key`, lida por `resource.Get`. A política é a mesma em qualquer máquina, e a chave de cada máquina é gerada pelo `make up`.
6. **Testes em dois níveis:**
   - `kyverno test platform/policies/tests`: casos positivos e negativos de cada política.
   - `scripts/render-check.sh`: todo chart × ambiente renderizado passa nas políticas. Um values que viole uma política quebra o CI antes de chegar ao cluster.

## Consequências

- **O registry local é HTTP.** O admission controller roda com `allowInsecureRegistry`. Em EKS, com o GHCR em HTTPS, essa flag sai.
- **Assinatura local é offline:** signing config sem Rekor, e o attestor ignora tlog e SCT. Isso é aceitável para a chave de uma máquina de dev. A imagem que vai para staging e prod é a do CI, keyless e com tlog público.
- **A verificação adiciona latência** na criação de pods (uma ida ao registry por imagem). O timeout do webhook é de 30 s.
- **`failurePolicy` padrão (Fail):** se o Kyverno cair, nenhum pod de projeto é criado. Isso é intencional: falhar fechado. O runbook `kyverno-indisponivel.md` cobre o caso.
