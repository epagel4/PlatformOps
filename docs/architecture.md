# PlatformOps: arquitetura da plataforma

PlatformOps é a plataforma de execução dos serviços de quatro projetos anteriores: InstaPay, ShopFlow, TenantHub e FraudGuard.
Ela roda localmente em kind, e os mesmos charts e manifestos valem para EKS. O Terraform deste repositório provisiona o EKS.

Status: Fase 1 aprovada em 2026-11-15, com todas as recomendações da seção 8 aceitas.

## 1. Inventário: o que vai para a plataforma

Todos os 15 serviços usam Java 21 e Spring Boot 3.5.16, e todos já expõem o Actuator.

| Projeto | Serviços (Deployments) | Dependências de dados | Tracing hoje |
|---|---|---|---|
| InstaPay | payment-service, settlement-service | Postgres, Redis, Kafka | OTel (Micrometer) |
| ShopFlow | api-gateway, catalog, search, inventory, cart, order, payment, notification | 5 bancos Postgres, Kafka, Schema Registry, Debezium, Mongo, Elasticsearch, Redis, SMTP (MailHog) | OTel (Micrometer) |
| TenantHub | auth-server, core-service, gateway | Postgres (RLS), Redis, S3 (SeaweedFS) | não tem |
| FraudGuard | decision-service (gRPC+REST), stream-processor (Kafka Streams) | Redis, Kafka, TimescaleDB | não tem |

O traffic-generator do FraudGuard e o demo-spa do TenantHub são ferramentas e não entram na plataforma.

## 2. Diagrama da plataforma

```mermaid
flowchart TB
  dev([Dev]) -->|push / PR| gh[GitHub<br/>source + environments]
  gh --> ci[GitHub Actions<br/>build Jib · test · Trivy · Syft SBOM · Cosign · Infracost · tflint/checkov]
  ci -->|imagem assinada + SBOM attestation| reg[(Registry<br/>GHCR / local registry:5001)]
  ci -->|PR bump de tag| gh

  subgraph k8s[Cluster Kubernetes: kind local / EKS]
    direction TB
    subgraph ctl[Controle de entrega]
      argo[Argo CD<br/>app-of-apps + ApplicationSet]
      rollouts[Argo Rollouts<br/>canary 10→50→100 + AnalysisTemplate]
    end
    subgraph adm[Admissão e segredos]
      kyv[Kyverno<br/>assinatura · non-root · limits]
      eso[External Secrets]
      cm[cert-manager]
    end
    subgraph edge[Borda]
      gw[Ingress / Gateway<br/>TLS via cert-manager]
    end
    subgraph apps[Namespaces por projeto]
      ip[instapay]
      sf[shopflow]
      th[tenanthub]
      fg[fraudguard]
    end
    subgraph data[Dados in-cluster: só local]
      pg[(CloudNativePG)]
      kafka[(Kafka KRaft)]
      redis[(Redis)]
      other[(Mongo · ES · SeaweedFS · Timescale)]
    end
    subgraph obs[Observabilidade]
      otel[OTel Collector<br/>agent DaemonSet + gateway]
      prom[Prometheus Operator<br/>+ Alertmanager]
      loki[(Loki)]
      tempo[(Tempo)]
      graf[Grafana<br/>RED · USE · SLO]
    end
    keda[KEDA<br/>HPA por lag Kafka]
    chaos[Chaos Mesh]
  end

  argo -->|sync| apps
  argo -->|sync| ctl & adm & obs
  reg -->|pull| apps
  kyv -.->|verifica assinatura no admission| apps
  eso -->|Secret| apps
  gw --> ip & sf & th & fg
  apps -->|OTLP traces| otel
  apps -->|stdout JSON com traceId| otel
  prom -->|scrape /actuator/prometheus<br/>com exemplars| apps
  otel --> tempo & loki
  prom --> graf
  loki --> graf
  tempo --> graf
  rollouts -->|consulta erro e p99| prom
  keda -->|lag| kafka
  chaos -.->|pod kill · latência · falha de banco| apps & data
  apps --> data

  subgraph aws[AWS: Terraform, validado com plan]
    vpc[VPC 3 AZ] --- eks[EKS] --- rds[(RDS Postgres)] --- ec[(ElastiCache)] --- msk[(MSK)]
    iam[IAM least privilege<br/>IRSA / Pod Identity]
  end
  eks -. mesmo chart, values de prod .- k8s
```

Em EKS, a camada "Dados in-cluster" é substituída por RDS, ElastiCache e MSK. Os charts não mudam: só os values (endpoints e o `ClusterSecretStore` da AWS) mudam.

## 3. Fluxo de entrega (GitOps)

```mermaid
sequenceDiagram
  participant D as Dev
  participant CI as GitHub Actions
  participant R as Registry
  participant G as environments/ (Git)
  participant A as Argo CD
  participant K as Kyverno
  participant RO as Argo Rollouts
  participant P as Prometheus
  D->>CI: merge em main (repo do serviço)
  CI->>CI: test · Jib distroless · Trivy · Syft
  CI->>R: push imagem + cosign sign + attest SBOM
  CI->>G: PR "dev: payment-service → sha-abc" (auto-merge em dev)
  A->>G: detecta mudança
  A->>K: apply Rollout
  K-->>A: aceita só imagem assinada, non-root e com limits
  A->>RO: Rollout atualizado
  RO->>RO: canary 10%
  RO->>P: AnalysisRun (taxa de erro, p99)
  alt métricas ok
    RO->>RO: 50% → 100%
  else métricas violadas
    RO->>RO: abort + rollback para a stable (sem humano)
  end
  D->>G: PR de promoção dev→staging→prod (revisão humana)
```

## 4. Observabilidade: um traceId do log ao trace

1. A aplicação emite span via Micrometer Tracing, por OTLP, para o OTel Collector, que envia para o Tempo.
2. A aplicação loga JSON estruturado (formato ECS nativo do Boot 3.5) com `trace.id` em stdout. O collector agent (filelog) lê e envia para o Loki.
3. O Prometheus faz scrape de `/actuator/prometheus` com exemplars que carregam o traceId.
4. No Grafana: um ponto do p99 abre o trace pelo exemplar. O trace abre os logs (trace→logs). Uma linha de log abre o trace (derived field).

## 5. Estrutura do repositório

Proposta: um monorepo com as pastas que o enunciado pede. A justificativa está no ADR-0001.

```
PlatformOps/
├── Makefile                  # make up | down | images | test | demo-canary | demo-unsigned | load
├── cluster/                  # kind-config.yaml (1 control-plane + 2 workers), registry local
├── scripts/                  # bootstrap reprodutível (checa versões, cria cluster, instala Argo, semeia Git)
├── platform/
│   ├── helm/
│   │   ├── spring-boot-lib/  # library chart: probes Actuator, HPA/KEDA, PDB, NetworkPolicy, securityContext, Rollout
│   │   ├── spring-boot-lib-tests/  # chart-fixture + suítes helm unittest da lib
│   │   └── apps/             # 1 chart fino por projeto (instapay, shopflow, tenanthub, fraudguard) que consome a lib
│   ├── catalog.tsv           # projeto → serviço → repositório → módulo Gradle (fonte do make images)
│   ├── addons/               # values pinados de cada componente (argo-cd, kyverno, kube-prometheus-stack, loki, tempo…)
│   ├── policies/             # ClusterPolicies Kyverno + testes (kyverno test)
│   ├── observability/        # dashboards (JSON), PrometheusRules, specs de SLO (Sloth) e regras geradas
│   ├── build/                # init script Gradle que aplica Jib sem alterar os repos dos projetos
│   └── chaos/                # experimentos Chaos Mesh
├── environments/             # repositório de ambientes do GitOps
│   ├── bootstrap/            # Application raiz (app-of-apps)
│   ├── platform/             # Applications dos addons
│   └── {dev,staging,prod}/   # values por ambiente e por projeto (tags de imagem vivem aqui)
├── infra/terraform/
│   ├── modules/              # network, eks, rds, elasticache, msk, iam
│   ├── live/{staging,prod}/  # composição dos módulos + backend S3 com lock
│   └── tests/                # terraform test (mock_provider) + Terratest opcional
├── loadtest/k6/
├── .github/workflows/        # images, platform-ci (helm unittest, kubeconform, kyverno test), terraform (+ Infracost), promote
└── docs/
    ├── architecture.md · adr/ · slo.md · cost.md
    ├── chaos/ · runbooks/ · postmortems/
```

Os serviços continuam nos repositórios deles (`../instapay` etc.).
`make images` gera as imagens a partir desses repositórios com Jib, aplicado por um init script Gradle. Nenhum build dos projetos muda.

### Dados locais (definido na Fase 3)

| Dependência | Local (kind) | EKS |
|---|---|---|
| Postgres | 1 Cluster CloudNativePG por projeto, **no namespace do projeto**: o Secret `<projeto>-pg-app` fica junto de quem o usa, e a NetworkPolicy só aceita o próprio namespace | RDS Postgres |
| Redis | Valkey 8.1 por projeto, só cache (sem persistência, `volatile-lru`) | ElastiCache for Valkey |
| Kafka | 1 broker KRaft compartilhado no namespace `data` | MSK |

Os templates de dados locais ficam na lib (`lib.localData`) e são ligados por `localData.*.enabled`. Em prod eles ficam desligados e os values apontam para os serviços gerenciados.

## 6. Orçamento de recursos (máquina: 16 GB RAM, 8 CPU)

Esta é a restrição que mais pesa no desenho. A tabela é uma estimativa de requests de memória e será medida na Fase 2.

| Bloco | Componentes | Memória estimada |
|---|---|---|
| Kubernetes | kind (3 nós) e kube-system | ~0,8 GB |
| Plataforma | Argo CD e Rollouts, Kyverno, cert-manager, ingress/gateway, ESO, KEDA | ~1,6 GB |
| Observabilidade | Prometheus, Alertmanager, Grafana, Loki, Tempo, OTel (agent + gateway) | ~2,0 GB |
| Dados, núcleo | 1 CNPG com bancos por serviço, 1 Kafka KRaft, Redis, SeaweedFS, Timescale | ~2,0 GB |
| Dados, ShopFlow | Mongo, Elasticsearch, Schema Registry, Debezium Connect | ~2,6 GB |
| Apps | 15 JVMs a ~320 MB (perfil enxuto: SerialGC, MaxRAMPercentage, CDS) | ~4,8 GB |
| **Total com todos os serviços** | | **~13,8 GB** |

Medição da Fase 2 (`docker stats`): os 3 nós do kind, com kube-system, cert-manager e Envoy Gateway, usam 1,86 GiB (control-plane 1,23, workers 0,31 cada), mais 38 MiB do registry. A linha "Kubernetes" da tabela estava subestimada em cerca de 0,6 GB.

Medição da Fase 4: plataforma + observabilidade + InstaPay (2 serviços, Postgres, Valkey) + Kafka usam **7,4 GiB** (workers 3,1 e 2,4; control-plane 1,9). Com Docker em 11,7 GiB, sobram ~4,3 GiB para Argo CD, TenantHub e FraudGuard na Fase 5, o que é apertado. O `make up` do zero leva ~6m40s (a observabilidade acrescenta ~4 min).

### Fases 5–6: o perfil default da Q3 não coube (medido)

Com Argo CD, ESO, KEDA, Kyverno, Argo Rollouts e as 7 JVMs dos três projetos, a VM do Docker (12 GB, 8 vCPU) ficou sem margem: memória livre perto de 150 MB, swap em uso, 25% de iowait e 35% de CPU em kernel. O efeito em cascata, observado:

1. O apiserver fica lento. Ele tem 2 GB de RSS, por causa dos 109 CRDs, que são o maior custo fixo do control plane.
2. Os controllers de uma réplica perdem a lease de liderança e reiniciam: Envoy Gateway (a borda cai junto, porque o proxy perde o xDS), Kyverno (com `failurePolicy: Fail`, nada é admitido), CNPG, KEDA, controller-manager e scheduler.
3. As JVMs que sobem juntas disputam CPU, a `startupProbe` as mata no meio do boot, e elas recomeçam. O contexto Spring chegou a levar 198 s para iniciar.

| Correção | Por quê |
|---|---|
| etcd com `unsafe-no-fsync` (kind) | o fsync do WAL tinha 3% acima de 128 ms |
| leader election desligado nos controllers de 1 réplica, leases de 60 s no control plane | um controller de uma réplica não ganha nada com eleição, só risco |
| ApplicationSet com RollingSync (um projeto por vez) | evita o startup simultâneo das JVMs |
| `startupProbe` até 5 min; probes com timeout de 5 s | um nó saturado não deve virar restart |
| JIT só C1 em dev (`global.extraJavaOpts`) | corta a CPU de boot; a calibração continua medida sem a flag |
| Grafana com limite de CPU | o índice de busca do Grafana 13 consumia ~4 cores |
| só os buckets de SLO no histograma (sem `percentiles-histogram` global), scrape de 30 s | o Prometheus estava a 1 CPU |
| Kyverno só com o admission controller | o reports-controller custava ~0,4 CPU contínuo |
| **TenantHub em `PROFILE=full`** | 3 JVMs mais Postgres, Valkey e SeaweedFS: ~1,1 GB |

Resultado: o **perfil default passa a ser InstaPay + FraudGuard**. O TenantHub sobe com `make up PROFILE=full`, que precisa de cerca de 14 GB para o Docker. As specs de SLO, os alertas e o runbook do gateway do TenantHub continuam valendo: as regras avaliam assim que o perfil full estiver no ar.

O total com todos os serviços não cabe no Docker Desktop de uma máquina de 16 GB sem swap. Os projetos anteriores já registraram swap nesta máquina. A proposta, na Q3, é separar a subida por perfis.

## 7. Ambientes

| Ambiente | Onde roda | Conteúdo |
|---|---|---|
| dev | kind (namespace por projeto) | tudo do perfil ativo, canary e caos |
| staging | kind (namespaces `*-staging`) | só os 3 serviços com SLO, 1 réplica; serve para demonstrar a promoção por PR |
| prod | EKS (Terraform) | renderizado e validado no CI (kubeconform e Kyverno CLI); não roda localmente |

## 8. Decisões (recomendações aceitas em 2026-11-15)

Cada pergunta traz a minha recomendação. As que alteram a stack obrigatória estão marcadas com ⚠.

- **Q1 ⚠ Borda: ingress-nginx foi aposentado.** O projeto foi arquivado em março de 2026 e não recebe mais correções de segurança. Recomendo Gateway API com Envoy Gateway. O cert-manager e o Argo Rollouts (pelo plugin Gateway API) funcionam com ele. O ADR de borda registra o ingress-nginx como requisito original e o motivo da troca. A alternativa é manter o ingress-nginx v1.15.1 pinado, com um ADR de risco aceito.
- **Q2 ⚠ LocalStack agora exige auth token** desde a versão 2026.03.0, o que quebra o critério de "clone em máquina limpa". Recomendo:
  - CI sem token: `terraform validate`, tflint, checkov, `terraform test` com `mock_provider` e Infracost.
  - Um job `plan` contra LocalStack que só roda se existir o secret `LOCALSTACK_AUTH_TOKEN`. Esse token é gratuito para uso não comercial.

  O `make up` não depende de LocalStack.
- **Q3 Perfis de subida.** Recomendo:
  - `make up` = plataforma + InstaPay + TenantHub + FraudGuard (~11 GB). Cobre todos os critérios de aceite.
  - `make up PROFILE=full` = adiciona o ShopFlow inteiro. Exige cerca de 14 GB para o Docker (CI runner ou máquina maior).

  Em ambos os perfis, Chaos Mesh e KEDA só sobem quando a fase deles precisar.
- **Q4 Origem do Git para o Argo CD.** O Argo precisa de um Git acessível pelo cluster, e a promoção por PR precisa de PRs. Recomendo criar um repositório no GitHub (a conta `epagel4` já está autenticada no `gh`). Ele seria a fonte do Argo e do Actions, com imagens no GHCR assinadas keyless (OIDC). Localmente, o `make images` assina com uma chave Cosign gerada por máquina. A política Kyverno aceita as duas identidades.

  A alternativa é um Gitea dentro do cluster, semeado pelo `make up`. Funciona offline e mantém o padrão local-only dos outros projetos, mas a parte "PR e Actions" fica só no GitHub.
- **Q5 Imagens em máquina limpa.** Isto depende da Q4. Com GitHub, o `make up` puxa imagens assinadas do GHCR e não precisa dos repositórios irmãos. Sem GitHub, a máquina limpa precisa dos quatro repositórios clonados lado a lado (`make up` chama `make images`).
- **Q6 TenantHub e FraudGuard não têm tracing.** Recomendo adicionar `micrometer-tracing-bridge-otel` e o exporter OTLP nos dois repositórios, cerca de 2 linhas por build-logic. A alternativa é injetar o OTel Java agent pelo OTel Operator, que não muda código mas custa cerca de 60 MB por pod e aumenta o startup. Esta é a única mudança proposta fora deste repositório.

### Comportamento sem Kafka (aprendido no game day de 2026-11-16)

| Projeto | Sem broker |
|---|---|
| FraudGuard | decide normalmente; os eventos vão para um spool em disco (`/tmp`, limite de 128 Mi) e são reenviados na volta |
| InstaPay | a transferência interna não depende do Kafka; a **interbancária falha em 20 s** (`settlement.timeout`, prazo de liquidação do Pix) e não fica pendente |
