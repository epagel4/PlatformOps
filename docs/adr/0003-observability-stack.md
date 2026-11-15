# ADR-0003: stack de observabilidade (Prometheus Operator, Loki, Tempo, OTel Collector, Grafana)

- Status: Aceito
- Data: 2026-11-15

## Contexto

Precisamos de métricas, logs e traces correlacionados por traceId; dashboards RED e USE; SLOs com alertas multi-window multi-burn-rate; e métricas que o Argo Rollouts consulte durante o canary. Tudo precisa rodar em uma máquina de 16 GB e ter equivalente em EKS. Os serviços já usam Micrometer, e o Boot 3.5 tem logging estruturado ECS nativo.

## Decisão

| Sinal | Escolha | Alternativa descartada | Por quê |
|---|---|---|---|
| Métricas | kube-prometheus-stack (Prometheus Operator, Alertmanager, kube-state-metrics, node-exporter) | Mimir, VictoriaMetrics | O ServiceMonitor e a PrometheusRule são a interface padrão, e o Sloth e o Rollouts falam PromQL. Mimir só se justifica com retenção e escala multi-cluster. |
| Traces | **Tempo** (monolítico) | Jaeger v2 | Integração nativa no Grafana: exemplar→trace, trace→logs e trace→métricas. Armazena em objeto (S3 em EKS), sem Elasticsearch ou Cassandra. O Jaeger exigiria uma segunda UI para fazer a correlação. |
| Logs | **Loki** (single-binary local; simple-scalable com S3 em EKS) | ELK/OpenSearch | Indexa só labels e custa uma fração da memória. Aceita OTLP nativo desde a versão 3. |
| Coleta | **OTel Collector**: agent (DaemonSet, receiver filelog + OTLP) + gateway (Deployment, batch, tail sampling) | Promtail (descontinuado), Grafana Alloy | Usa um único agente vendor-neutral para logs e traces. As métricas continuam por pull do Prometheus, para manter o Actuator/Micrometer sem mudanças. |
| Visualização | Grafana, com datasources e dashboards provisionados como código (ConfigMaps com o label do sidecar) | — | — |
| SLO | Sloth (CLI no CI, que gera PrometheusRules versionadas) | Pyrra (operador) | Não adiciona nenhum pod. As regras geradas ficam revisáveis no PR. A decisão final é da Fase 8. |

**Contrato de correlação** (vale para todo serviço; a lib Helm injeta as variáveis):

- `management.otlp.tracing.endpoint=http://otel-gateway.observability:4318/v1/traces`
- `logging.structured.format.console=ecs`, cujo JSON contém `trace.id` e `span.id`.
- `management.metrics.distribution.percentiles-histogram.http.server.requests=true`, para o p99 via `histogram_quantile` e para os exemplars.
- Label `service.name` igual ao nome do Deployment nas três fontes.

## Consequências

- Em EKS, Loki e Tempo passam a usar S3 (bucket e IAM no Terraform). O Prometheus pode fazer remote-write para o Amazon Managed Prometheus, sem mudar regras ou dashboards.
- TenantHub e FraudGuard ainda não emitem traces. Veja a Q6 em `docs/architecture.md`.
- Amostragem: 100% em dev. Em prod, tail sampling no gateway: 100% de erros e lentos, 10% do resto.
- Orçamento estimado de memória da stack: ~2 GB (`docs/architecture.md`, seção 6).

## Adendo da implementação (Fase 4, 2026-11-15)

- **Charts**: os charts do Grafana em `grafana/helm-charts` pararam em Loki 3.6, Tempo 2.9 e Grafana 12.3. Os mantidos estão em `grafana-community`: Loki 3.7 e **Tempo 3.1**.
- **Coletores**: são dois releases do mesmo chart. `otel-gateway` (Deployment, só traces) e `otel-agent` (DaemonSet, só logs). As métricas continuam por pull.
- **Sem metrics-generator do Tempo** (service graph e span metrics): o RED já vem do Micrometer. Fica para quando houver serviço sem Micrometer.
- **Correlação log↔trace**: usa o `trace_id` do registro OTLP (structured metadata no Loki), e não uma regex no corpo do log. Não depende do formato do JSON nem quebra se o campo mudar de posição.
