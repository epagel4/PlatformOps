# Terraform: AWS para staging e prod

```
infra/terraform/
├── bootstrap/            # bucket do state (S3 versionado, KMS, TLS-only, lock nativo use_lockfile)
├── modules/
│   ├── network/          # VPC /16, 3 AZs: público /22, privado /20 (nós), dados /21 sem rota externa; flow logs com KMS
│   ├── eks/              # EKS 1.35, API privada por default, access entries, KMS nos Secrets, audit log, IMDSv2 hop 1, Graviton
│   ├── rds/              # Postgres 17 por projeto: Multi-AZ, KMS, senha master no Secrets Manager (fora do state), force_ssl
│   ├── elasticache/      # Valkey 8.1: TLS, KMS, failover Multi-AZ, AUTH no Secrets Manager (platformops/<env>/<proj>/cache)
│   ├── msk/              # Kafka 3 brokers: TLS + IAM (sem anônimo), RF 3 / min.insync 2, lag por partição (KEDA)
│   └── iam/              # IRSA por ServiceAccount: ESO só platformops/<env>/*; Kafka só os tópicos/grupos de cada serviço
└── live/{staging,prod}/  # composição + backend S3 (key <env>/terraform.tfstate)
```

## Como o kind mapeia para a AWS

| kind (dev) | AWS (staging/prod) | O que muda nos values (environments/<env>/) |
|---|---|---|
| CNPG por projeto | `module.rds[projeto]` | `localData.postgres.enabled: false`, `SPRING_DATASOURCE_URL`, ExternalSecret do `rds!…` |
| Valkey por projeto | `module.cache[projeto]` | `rediss://…`, AUTH via ExternalSecret |
| Kafka KRaft (ns data) | `module.msk` | bootstrap `:9098` IAM; NetworkPolicy de egress por `ipBlock` 10.40.32.0/19 |
| SeaweedFS | bucket S3 + IRSA do core-service | `s3.enabled: false` |
| secrets-vault (ns) | Secrets Manager + IRSA do ESO | só o `ClusterSecretStore platform` muda |

O CIDR de dados (`10.40.32.0/19`) é testado nos dois lados: `modules/network/tests` verifica que as subnets de dados são esse /19, e os values de staging/prod liberam exatamente ele nas NetworkPolicies (renderizadas e validadas no `render-check`).

## Validação sem conta AWS (decisão Q2)

| Verificação | Comando | Resultado (2026-11-15) |
|---|---|---|
| Formatação | `terraform fmt -recursive -check` | ok |
| Sintaxe/tipos | `terraform validate` (módulos, live, bootstrap) | ok |
| Testes com `mock_provider` | `terraform test` em cada módulo + `live/prod` (apply mockado da composição inteira) | 15 testes, 15 passam |
| Lint (ruleset AWS 0.50) | `tflint --recursive` | 0 achados |
| Segurança | `checkov` 3.4.5 | 329 passam, 0 falham; 7 checks pulados com justificativa em `.checkov.yaml` |
| Custo | Infracost no PR (`.github/workflows/terraform.yml`) | precisa de `INFRACOST_API_KEY`; sem a chave o job só avisa |
| Plan real | job `localstack-plan` | só com `LOCALSTACK_AUTH_TOKEN` (LocalStack exige token desde 2026.03) |

Bugs que os testes pegaram antes de qualquer `apply`:
- **`for_each` sobre IDs de security group** que só existem depois do apply do EKS. Um `plan` real falharia ("Invalid for_each argument"). Corrigido com `count`, cujo tamanho é conhecido no plan. O teste da composição de prod pegou isso; os testes de módulo isolados não pegavam.
- **Permissões de Kafka do InstaPay** com nomes de tópico e grupo inventados. Agora seguem os nomes reais do código (`settlement.requests`, `settlement.results`, grupos `payment-service` e `settlement-service`). O teste garante que o FraudGuard não alcança os tópicos do InstaPay.

## Aplicar (com conta AWS)

```bash
cd infra/terraform/bootstrap && terraform init && terraform apply          # uma vez: bucket do state
cd ../live/staging && terraform init && terraform plan -out plan && terraform apply plan
# saídas → environments/staging/*/values.yaml (endpoints) e anotações IRSA das ServiceAccounts
```
