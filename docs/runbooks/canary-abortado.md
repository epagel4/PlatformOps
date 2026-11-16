# Runbook: canary abortado (Rollout Degraded)

**Sintoma:** `kubectl argo rollouts -n instapay get rollout payment-service` mostra `Degraded` / `RolloutAborted`; alerta do Argo ou da análise.
**Estado do sistema:** seguro. 100% do tráfego já voltou para a stable; os pods novos foram escalados a zero.

1. Por que abortou: `kubectl -n instapay get analysisrun --sort-by=.metadata.creationTimestamp | tail -1` e `kubectl -n instapay describe analysisrun <nome>`: `error-rate` ou `p99-latency`, com os valores medidos.
2. **Reverter o Git** (o Git ainda aponta para a versão ruim): `git revert <commit do images.yaml>`. Depois disso o Rollout volta a `Healthy` com a stable como desejada. Sem o revert, o próximo sync tentaria a versão ruim de novo.
3. Abrir issue no repositório do serviço com o AnalysisRun e o link do trace de uma requisição com erro (Grafana → exemplar).
4. Falso positivo (ex.: Prometheus fora durante a análise)? Ver `docs/adr/0007` (falha fechado é intencional). Repetir com `kubectl argo rollouts retry rollout payment-service -n instapay` só depois de confirmar que a métrica está saudável.

## Rollout pausado por análise Inconclusive

**Sintoma:** `Paused` com `InconclusiveAnalysisRun`. Significa que o canary não teve amostra, porque recebeu zero requisições na janela. A análise devolve -1, e não há sucesso nem falha (ADR-0007).

1. Há tráfego real? `kubectl -n instapay get httproute payment-service -o yaml`: o peso do canary é > 0? No Prometheus, `rate(http_server_requests_seconds_count{rollouts_pod_template_hash="<hash do canary>"}[1m])` dá algum valor?
2. **Sem tráfego legítimo** (dev, madrugada): decida com evidência manual (smoke no host do canary) e rode `kubectl argo rollouts promote payment-service -n instapay`, ou `abort`.
3. **O status ficou preso** numa análise antiga (aconteceu na Fase 7, depois de abort + revert + retry; o controller loga `Skipping canary/stable ReplicaSet reconciliation: inconclusive analysis`):
   ```bash
   kubectl -n instapay delete analysisrun --all
   kubectl -n instapay patch rollout payment-service --subresource=status --type merge \
     -p '{"status":{"pauseConditions":null,"controllerPause":false,"canary":{"currentBackgroundAnalysisRunStatus":null}}}'
   ```
   Antes, confirme que `spec.template` aponta para a versão desejada (a stable): o controller converge para o spec.
