# Observabilidade

Os três sinais (métricas, logs e traces) ficam ligados pelo mesmo `traceId`. A prova automatizada é `scripts/check-correlation.sh`.

![RED](img/grafana-red-service.png)

## Fluxo

| Sinal | Origem | Caminho | Destino |
|---|---|---|---|
| Traces | Micrometer Tracing (bridge OTel) | OTLP/HTTP → `otel-gateway` (k8sattributes, batch) | Tempo |
| Logs | stdout em JSON ECS (`LOGGING_STRUCTURED_FORMAT_CONSOLE=ecs`) | arquivo do pod → `otel-agent` (DaemonSet, filelog) | Loki (OTLP nativo) |
| Métricas | `/actuator/prometheus` na porta de management (8090) | ServiceMonitor gerado pela lib | Prometheus (com exemplars) |

## Contrato de correlação

Tudo isto é injetado pela `spring-boot-lib`, sem mudar código de serviço:

- `MANAGEMENT_OTLP_TRACING_ENDPOINT` e `MANAGEMENT_TRACING_SAMPLING_PROBABILITY` vêm de `global.otlpEndpoint` e `global.tracingSamplingProbability`. Sem endpoint, a lib desliga o tracing (`MANAGEMENT_TRACING_ENABLED=false`), em vez de deixar o exporter falhando em loop.
- O log ECS do Spring traz `traceId` e `spanId` no topo do JSON. O agente:
  1. faz o parse do JSON;
  2. promove `traceId`/`spanId` para o `trace_id`/`span_id` do registro OTLP (o Loki guarda como structured metadata) e `log.level` para severidade;
  3. remove os campos parseados, para não duplicar o JSON inteiro como metadata. O corpo continua consultável com `| json`.
- `service.name` do log é o nome do Deployment ou StatefulSet, o mesmo do trace (`spring.application.name`) e do label `service` da métrica.
- O Micrometer publica exemplars com `trace_id` no histograma `http_server_requests_seconds_bucket`. O Prometheus guarda esses exemplars (`exemplar-storage`).

## Navegação no Grafana

- **Métrica → trace**: no painel "Latência p50/p95/p99" do dashboard RED, cada ponto (exemplar) do p99 abre o trace no Tempo.
- **Trace → logs**: no Tempo, "Logs for this span" consulta o Loki com `service_name` e filtra pelo traceId.
- **Log → trace**: no Loki, o campo `trace_id` vira link para o Tempo (derived field do tipo label).
- **Trace → métrica**: do span, o link "p99 do serviço" abre a latência daquele namespace.

## Dashboards (como código)

`platform/observability/dashboards/*.json`, provisionados por ConfigMap com o label `grafana_dashboard=1`:

- **RED por serviço**: rate, fração de 5xx, p50/p95/p99 com exemplars, rate, erros e p99 por rota.
- **USE por serviço**:
  - CPU: uso × request × limit e throttling CFS;
  - memória: working set × request × limit;
  - JVM: heap e pausa de GC;
  - Hikari: conexões ativas, máximo e pendentes;
  - restarts, OOMKilled e timeouts de conexão.

![USE](img/grafana-use-service.png)

Validação: cada query de cada painel é executada contra o Prometheus com as variáveis preenchidas, e tem que devolver dados. Na primeira rodada, o stat de 5xx sem nenhum erro devolvia vazio ("No data", que num incidente é ambíguo). Ele agora usa `or vector(0)`.

## Acesso local

- Grafana: https://grafana.platformops.localhost. O usuário é `admin`; a senha fica no Secret `observability/grafana-admin`, gerado no `make up`:

  ```bash
  kubectl --context kind-platformops -n observability get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d
  ```
- Prometheus, Loki e Tempo não são expostos no Gateway. Use `kubectl port-forward` ou o proxy do API server, como faz o script de correlação.
