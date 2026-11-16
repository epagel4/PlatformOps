# SLOs e alertas de burn rate

Fonte: `platform/observability/slo/specs/*.yaml` (Sloth). As PrometheusRules em `slo/rules/` são geradas (`make slo`); o CI falha se estiverem desatualizadas. Janela: 30 dias.

| Serviço | SLI | Objetivo | Orçamento (30 d) | Por quê |
|---|---|---|---|---|
| InstaPay `payment-service` | requisições sem 5xx | 99,5% | 3h36 de erro total | Pix: 4xx de regra de negócio (saldo, limite) não é falha do serviço |
| | requisições < 300 ms | 99% | 1% lentas | transferência interna é síncrona para o usuário |
| FraudGuard `decision-service` | sem 5xx | 99,9% | 43 min | está no caminho da autorização do cartão |
| | < 50 ms | 99% | | o cliente usa deadline de 30 ms (README do FraudGuard) |
| TenantHub `gateway` | sem 5xx | 99,5% | | porta de entrada da API; 429 (rate limit por plano) é esperado |
| | < 300 ms | 99% | | |

Os SLIs vêm de `http_server_requests_seconds_*` do Actuator, excluindo `/actuator/*`. Para o SLI de latência, a lib publica buckets fixos em 50, 100, 300 e 500 ms (`MANAGEMENT_METRICS_DISTRIBUTION_SLO_HTTP_SERVER_REQUESTS`). Assim, "abaixo de 300 ms" é uma contagem exata de bucket, e não uma interpolação.

## Alertas: multi-window, multi-burn-rate

O Sloth gera, para cada SLO, os quatro pares de janelas do SRE Workbook:

| Severidade | Janela longa / curta | Burn rate | Orçamento consumido quando dispara |
|---|---|---|---|
| page (critical) | 1h / 5m | 14,4× | 2% em 1 h |
| page (critical) | 6h / 30m | 6× | 5% em 6 h |
| ticket (warning) | 1d / 2h | 3× | 10% em 1 dia |
| ticket (warning) | 3d / 6h | 1× | 10% em 3 dias |

As duas janelas precisam estar acima do limite. A longa evita alerta por pico de segundos. A curta faz o alerta parar logo que o problema acaba.

Todo alerta carrega dois links:
- `runbook_url`: `docs/runbooks/slo-<serviço>.md`;
- `dashboard`: o RED do serviço no Grafana.

## Evidência: k6 queimando o orçamento

`scripts/demo-burn.sh` roda `loadtest/k6/slo-burn.js` e acompanha os burn rates e os alertas. A carga sobe de 50/s, dentro da capacidade, até 220/s, cerca de 2× a capacidade de 3 pods medida em `docs/capacity.md`. A saída da execução está na seção "Execução" abaixo.

## Execução (2026-11-16, `docs/evidence/fase8-burn.txt`)

| t | burn de latência 5m / 1h | Alertas no Alertmanager |
|---|---|---|
| 0–122 s (50/s, dentro da capacidade) | 3,6–4,5× / 2,3–3,2× | só warnings residuais da demo de canary anterior |
| **153 s** (rampa passa de ~100/s) | **13,3× / 8,8×** | **`PaymentServiceLatencyBudgetBurn` critical (page)**: par 30m/6h > 6× |
| 245 s | 63,9× / 45,4× | page continua |
| 397–489 s (220/s sustentado) | 100× / 55–58× | page continua: 100% das requisições acima de 300 ms |

k6: 38.802 requisições a 75/s efetivos (o servidor saturou abaixo dos 220/s pedidos), p99 de 9,2 s.

O alerta chegou ao Alertmanager com `severity=critical`, `sloth_severity=page`, `runbook_url=docs/runbooks/slo-payment-service.md` e o link do dashboard RED. O runbook manda olhar o dashboard USE: CPU no limit e HPA no máximo (3 pods), ou seja, saturação. A mitigação documentada é aumentar `maxReplicas` por PR.

Leitura: o burn de 100× significa que, nesse ritmo, o orçamento de 30 dias acaba em ~7 horas. O par 1h/5m (14,4×) também passou do limite a partir de t=184 s.
