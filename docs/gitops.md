# GitOps: Argo CD, ambientes e promoção

## O que o Argo CD gerencia

O `make up` aplica à mão só `environments/bootstrap/root.yaml`. A partir dele, tudo vem do Git:

```
root (app-of-apps) → environments/argocd/kind/
├── AppProjects platform e apps   (origem, destinos e tipos de objeto permitidos)
├── platform-secrets       wave -2  platform/addons/secrets      (ClusterSecretStore + RBAC do leitor)
├── platform-observability wave -1  platform/observability        (dashboards, ExternalSecret do Grafana; Fases 6–8: políticas, SLOs)
└── ApplicationSet apps            1 Application por environments/dev/<projeto>/values.yaml
    ├── dev-instapay   → namespace instapay
    ├── dev-tenanthub  → namespace tenanthub
    └── dev-fraudguard → namespace fraudguard
```

Dentro de cada projeto, os dados (Cluster CNPG, Database, Valkey, SeaweedFS) e os ExternalSecrets têm `sync-wave: -1`: o Argo só cria os Deployments depois de os dados ficarem Healthy.

Os operadores (Envoy Gateway, cert-manager, CNPG, ESO, KEDA, kube-prometheus-stack, Loki, Tempo, OTel e o próprio Argo) são instalados pelo `scripts/up.sh` com Helm e versões pinadas em `platform/versions.env`. Ver o adendo do ADR-0001.

## Estrutura de um ambiente

```
environments/<env>/<projeto>/
├── values.yaml   # o que muda por ambiente: réplicas, endpoints, sampling, segredos
└── images.yaml   # só tag + digest de cada serviço (escrito pelo make images ou pelo CI)
```

A separação existe para a promoção ser uma cópia de arquivo. Promover é levar `images.yaml` de dev para staging. Os digests promovidos são exatamente os que rodaram e foram validados no ambiente anterior. Nenhum build é refeito.

## Onde cada ambiente roda

| Ambiente | Onde | Como é verificado |
|---|---|---|
| dev | kind (`make up`), namespace = projeto | Argo CD sincroniza a cada commit em `main` |
| staging | EKS staging (`infra/terraform/live/staging`) | `make test` e CI: `helm lint --strict` + kubeconform + Kyverno CLI com os values de staging |
| prod | EKS prod | Igual a staging, e o CODEOWNERS exige revisão em `environments/prod/` |

A arquitetura previa um staging dentro do kind (`*-staging`). Medido na Fase 5, a máquina não comporta outra cópia de Postgres, Kafka e JVMs. Staging e prod também apontam para dados gerenciados (RDS, ElastiCache, MSK) que não existem localmente. Por isso eles são renderizados e validados, mas não sobem no kind.

## Fonte Git do Argo CD no kind

O plano era usar um repositório no GitHub (Q4). Na Fase 5 a criação do repositório público não foi autorizada nesta sessão. Ficou a alternativa offline: o próprio clone é montado read-only nos nós do kind (`cluster/kind-config.yaml`, `extraMounts`), e o repo-server do Argo o lê como `file:///platformops`.

- **Consequência prática:** `git commit` em `main` = deploy em dev em até 60 s (`timeout.reconciliation`). Não precisa de push nem de credencial.
- **Não depende de rede:** funciona sem internet depois que as imagens base estão em cache.
- **Para usar o GitHub:** crie o repositório e faça o push. Troque `file:///platformops` pela URL em `environments/` e rode `GITOPS_REPO=<url> make up`. O workflow `promote.yml` passa então a abrir os PRs.

## Promoção

```bash
scripts/promote.sh dev staging            # todos os projetos
scripts/promote.sh staging prod instapay  # só um
```

O script copia `images.yaml`, cria a branch `promote/<de>-to-<para>-<timestamp>` e faz o commit. Com remote GitHub, ele também faz o push e abre o PR com `gh`; o mesmo script roda no workflow `.github/workflows/promote.yml` (`workflow_dispatch`). Só existem os caminhos dev→staging e staging→prod: pular etapa é recusado.

## Rollback

| O que voltar | Como |
|---|---|
| Configuração ou versão já promovida | `git revert` do commit/PR. O Argo reaplica. |
| Versão em canary (Fase 7) | Automático pelo Argo Rollouts, sem commit. Depois, reverter o `images.yaml` para o Git voltar a refletir o cluster. |
| Mudança manual no cluster (drift) | Desfeita pelo `selfHeal` em até 60 s. |
