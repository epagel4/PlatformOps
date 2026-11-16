# Runbook: canary abortado (Rollout Degraded)

**Sintoma:** `kubectl argo rollouts -n instapay get rollout payment-service` mostra `Degraded` / `RolloutAborted`; alerta do Argo ou da análise.
**Estado do sistema:** seguro. 100% do tráfego já voltou para a stable; os pods novos foram escalados a zero.

1. Por que abortou: `kubectl -n instapay get analysisrun --sort-by=.metadata.creationTimestamp | tail -1` e `kubectl -n instapay describe analysisrun <nome>`: `error-rate` ou `p99-latency`, com os valores medidos.
2. **Reverter o Git** (o Git ainda aponta para a versão ruim): `git revert <commit do images.yaml>`. Depois disso o Rollout volta a `Healthy` com a stable como desejada. Sem o revert, o próximo sync tentaria a versão ruim de novo.
3. Abrir issue no repositório do serviço com o AnalysisRun e o link do trace de uma requisição com erro (Grafana → exemplar).
4. Falso positivo (ex.: Prometheus fora durante a análise)? Ver `docs/adr/0007` (falha fechado é intencional). Repetir com `kubectl argo rollouts retry rollout payment-service -n instapay` só depois de confirmar que a métrica está saudável.
