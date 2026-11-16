# PlatformOps

Plataforma de execução em produção para os serviços de InstaPay, FraudGuard, TenantHub e ShopFlow:
- Kubernetes: kind local, EKS via Terraform;
- GitOps com Argo CD;
- canary com rollback automático;
- supply chain assinada;
- observabilidade correlacionada por traceId;
- SLOs com alertas de burn rate;
- caos e runbooks.

![Canary com rollback automático](docs/img/canary-rollback.gif)

*A release com regressão entra por um commit em `environments/dev`. O Argo Rollouts manda 10% do tráfego para ela, a análise mede erro de 21–25% e p99 de 0,7–0,8 s só nos pods novos, e o Rollouts aborta sozinho em 96 s. Para o usuário, o impacto total foi 0,59% de erros (`docs/evidence/fase7-canary.txt`).*

## Subir

Pré-requisitos: Docker com ~12 GB e 8 vCPU, `make`, `git`, `curl` e `python3`. Todo o resto (kind, kubectl, helm, cosign, syft, trivy, kyverno, terraform, tflint, sloth, k6 à parte) é baixado com versão pinada e sha256 verificado para `.bin/`. Os repositórios dos serviços ficam ao lado deste (`../instapay`, `../FraudGuard`, `../TenantHub`).

```bash
make up                 # cluster + addons + build/assinatura das imagens + Argo CD + apps (≈ 19 min do zero)
make up PROFILE=full    # + TenantHub (exige ~14 GB para o Docker; ver docs/architecture.md §6)
make smoke-apps         # fluxos reais pelo Gateway (HTTPS) e trace de cada um no Tempo
make demo-admission     # Kyverno: assinada entra; não assinada, root, sem limits e tag mutável são negadas
make demo-canary        # release com regressão (scripts/faulty-release.sh) → canary → rollback automático
make demo-burn          # k6 acima da capacidade → alerta de burn rate com runbook
scripts/chaos.sh 01|02|03   # experimentos de caos com carga e medição do SLI
make test policies slo  # helm unittest (36), lint por ambiente, kyverno test, render-check, regras de SLO em dia
make down
```

Os serviços ficam em `https://<nome>.platformops.localhost`: Grafana em `grafana.`, Argo CD em `argocd.`, InstaPay em `payment.` e FraudGuard em `fraud.`. Para o navegador confiar, importe `.certs/platformops-ca.crt`. A senha do Grafana está em `kubectl -n secrets-vault get secret grafana-admin`.

## O que há aqui

| Pasta | Conteúdo |
|---|---|
| `platform/helm/spring-boot-lib` | library chart: probes do Actuator, requests/limits, HPA ou KEDA (lag do Kafka), PDB, NetworkPolicy default-deny, securityContext restritivo, HTTPRoute, PodMonitor, Rollout (canary), ExternalSecrets, dados locais (CNPG, Valkey) |
| `platform/helm/apps/*` | um chart fino por projeto |
| `environments/<env>/<projeto>/` | `values.yaml` (o que muda por ambiente) e `images.yaml` (só os digests): promover = copiar `images.yaml` por PR (`scripts/promote.sh`) |
| `environments/argocd/` | app-of-apps, AppProjects, ApplicationSets por perfil |
| `platform/policies` | Kyverno 1.20 (CEL): assinatura, non-root, limits, registries por digest, com testes |
| `platform/observability` | dashboards RED/USE, specs Sloth e as regras geradas |
| `platform/rollouts` | análise do canary (erro e p99 só da revisão nova) |
| `platform/chaos` | 3 experimentos do Chaos Mesh |
| `infra/terraform` | VPC, EKS, RDS, ElastiCache, MSK e IAM (IRSA least-privilege), state remoto S3 com lock nativo; `terraform test` com mocks |
| `.github/workflows` | platform-ci, images (keyless), terraform (tflint, checkov, Infracost), promote |
| `docs/` | arquitetura, ADRs 0001–0007, SLOs, supply chain, GitOps, Terraform, caos, runbooks, postmortem, evidências |

## Fases

| Fase | Status | Evidência |
|---|---|---|
| 1. Arquitetura e ADRs | feito | [architecture](docs/architecture.md), [ADRs](docs/adr/) |
| 2. kind reprodutível, Gateway API + cert-manager | feito | `make smoke` |
| 3. Library chart, helm unittest, calibração | feito | [capacity](docs/capacity.md) |
| 4. Observabilidade e RED/USE | feito | [observability](docs/observability.md) |
| 5. Argo CD, ambientes, todos os serviços | feito (TenantHub no perfil full) | [gitops](docs/gitops.md), `docs/evidence/make-up-final.txt`, `fase5-smoke-apps.txt` |
| 6. Supply chain | feito | [supply-chain](docs/supply-chain.md), `fase6-admission.txt` |
| 7. Canary e rollback provocado | feito | GIF acima, `fase7-canary.txt` |
| 8. SLOs, burn rate, k6 | feito | [slo](docs/slo.md), `fase8-burn.txt` |
| 9. Terraform | feito (sem conta AWS: mocks, tflint, checkov) | [terraform](docs/terraform.md) |
| 10. Caos, game day, postmortem, runbooks | feito | [chaos](docs/chaos/), [postmortems](docs/postmortems/), [runbooks](docs/runbooks/) |

## Desvios do enunciado (todos com motivo registrado)

- **ingress-nginx → Envoy Gateway (Gateway API).** O ingress-nginx foi arquivado em março de 2026 (ADR-0004).
- **Fonte do Argo CD = o próprio clone montado no kind (`file://`), não o GitHub.** A criação do repositório público não foi autorizada nesta sessão. A promoção por PR e os workflows estão prontos para quando houver remote (docs/gitops.md).
- **Imagens do GHCR assinadas keyless só pelo CI.** Sem push para o GitHub, esse caminho não rodou. O local assina com chave da máquina, offline.
- **Atestação do SBOM verificada no build, não no admission.** O IVPOL do Kyverno 1.20 recusa a atestação cosign offline (ADR-0006).
- **Terraform validado sem conta AWS.** O LocalStack exige token desde 2026.03 e o Infracost exige API key; os dois jobs existem e rodam quando houver os secrets.
- **TenantHub fora do perfil default**, por medição de memória e iowait (docs/architecture.md §6).
- **ShopFlow sem chart.** Ele precisa de Mongo, Elasticsearch, Debezium e Schema Registry, e não cabe no laptop nem no perfil full medido.
