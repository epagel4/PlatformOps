# ADR-0002: Helm com library chart (e não Kustomize) para os serviços

- Status: Aceito
- Data: 2026-11-15

## Contexto

Os 15 serviços Spring Boot precisam do mesmo conjunto de objetos:

- Rollout/Deployment, Service, probes do Actuator, HPA (CPU) ou ScaledObject (KEDA);
- PDB, NetworkPolicy, ServiceMonitor e securityContext restritivo.

Eles variam em portas, recursos, dependências e réplicas, e cada ambiente muda alguns desses valores.

## Opções

| | Helm library chart | Kustomize (base + overlays) |
|---|---|---|
| Lógica condicional (HPA *ou* KEDA, Rollout *ou* Deployment) | sim, por template | só com patches por caso, que se multiplicam |
| Padrões centralizados e versionados | sim, `Chart.yaml` com versão semver | base copiada ou referenciada por URL |
| Testes unitários | `helm unittest` | não há equivalente maduro |
| Valores por ambiente | values files | overlays e patches |
| Legibilidade do resultado | requer `helm template` | YAML direto |

## Decisão

- **`platform/helm/spring-boot-lib`** é um library chart (`type: library`). Ele contém apenas `define`s: `lib.rollout`, `lib.service`, `lib.probes`, `lib.hpa`, `lib.scaledobject`, `lib.pdb`, `lib.networkpolicy`, `lib.servicemonitor`, `lib.securitycontext`.
- **Um chart de aplicação por projeto** (`platform/helm/apps/<projeto>`) depende da lib.
  - Ele itera sobre `services:` nos values e adiciona o que for específico do projeto, por exemplo os tópicos Kafka do ShopFlow ou o Service gRPC do FraudGuard.
  - São 4 charts finos, e não 15. Os serviços de um projeto compartilham segredos e dependências.
- **Valores por ambiente** ficam em `environments/<env>/<projeto>.yaml`. O Argo CD aplica esses values sobre o chart.
- **Kustomize** fica restrito aos addons de terceiros que só publicam YAML. Nesse caso o Argo usa `kustomize` diretamente.

## Consequências

- Cada template da lib tem teste em `helm unittest`, cobrindo os defaults seguros e cada desvio permitido.
- O CI roda `helm template` + `kubeconform` para os 3 ambientes, e o resultado também passa pelo `kyverno test`. A política de admissão vale antes do cluster.
- Uma mudança na lib exige bump de versão. Os charts de app atualizam a dependência de forma explícita.
