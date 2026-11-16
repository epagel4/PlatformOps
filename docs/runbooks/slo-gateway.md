# Runbook: SLO do gateway (tenanthub)

Alertas: `GatewayAvailabilityBudgetBurn` e `…LatencyBudgetBurn` (Sloth, `platform/observability/slo/rules/gateway.yaml`).
Severidade `critical` (page) = queimando ≥ 6× (o orçamento do mês acaba em ≤ 5 dias). `warning` (ticket) = 1–3×.

**O que o serviço faz:** API multi-tenant (porta de entrada). **Depende de:** auth-server (JWKS, token), core-service, Valkey (rate limit; acima de 200 ms vira limite local).

## 1. Confirmar (2 min)

1. Grafana → dashboard **RED por serviço** (`namespace=tenanthub`, `service=gateway`), link no próprio alerta.
   - Erros: quais `status` e quais `uri`? Um endpoint só ou todos?
   - Latência: p99 subiu junto com a taxa (saturação) ou sozinho (dependência lenta)?
2. Mudou algo? `kubectl -n argocd get application dev-tenanthub -o jsonpath='{.status.history[-1:]}'` e `git log -5 -- environments/*/tenanthub`.
   Canary em andamento? `kubectl argo rollouts -n tenanthub get rollout gateway` (só payment-service).

## 2. Mitigar primeiro, investigar depois

| Sinal | Ação |
|---|---|
| Começou logo após um deploy | `git revert` do commit em `environments/` (o Argo aplica em ≤ 60 s). Se for canary, o Rollouts já abortou sozinho: confirme com `kubectl argo rollouts get` e reverta o Git |
| Taxa alta + CPU no limite (dashboard **USE**) | Aumentar `maxReplicas` no values do ambiente (PR) ou, emergência, `kubectl -n tenanthub scale` (o self-heal desfaz: registre e corrija no Git em seguida) |
| Erros de conexão com dependência | Ir ao runbook da dependência abaixo; ver logs: no Grafana **Explore → Loki** `{k8s_namespace_name="tenanthub"} |= "ERROR"`, abrir o trace pelo `trace_id` |
| Pods reiniciando | `kubectl -n tenanthub describe pod`: OOMKilled → ver memória no USE; probe falhando → CPU do nó (`kubectl top nodes`) |

## 3. Investigar com o trace

Do ponto lento no gráfico de p99, abra o **exemplar** (losango) → trace no Tempo → o span mais longo diz onde o tempo foi (banco, Kafka, outro serviço). Do trace, **Logs for this span** abre as linhas do Loki do mesmo `trace_id`.

## 4. Encerrar

- O alerta page some sozinho quando a janela curta (5m/30m) volta abaixo do limite: não silencie, deixe esvaziar.
- Orçamento do mês: painel do SLO (`slo:period_error_budget_remaining:ratio`). Abaixo de 25%: congelar features do serviço até recuperar (política em `docs/slo.md`).
- Incidente com impacto ao usuário → postmortem sem culpados em `docs/postmortems/` (modelo: o do game day).
