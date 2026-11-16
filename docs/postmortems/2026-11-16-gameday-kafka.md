# Postmortem (game day): Kafka compartilhado indisponível por 3 minutos

- Data: 2026-11-16, 04:35–04:38 (BRT)
- Tipo: game day planejado (Chaos Mesh, `platform/chaos/03-kafka-outage.yaml`, `scripts/gameday-kafka.sh`)
- Formato: sem culpados. O objetivo é melhorar o sistema, não achar quem errou.
- Evidência bruta: `docs/evidence/chaos-03-gameday.txt`

## Resumo

O broker Kafka (namespace `data`, 1 nó KRaft compartilhado) ficou fora por 3 minutos sob carga: 40 decisões/s no FraudGuard e transferências interbancárias no InstaPay.
- **O FraudGuard absorveu a falha como projetado.** Não houve resposta 5xx; os eventos foram para o spool em disco (até 1,27 MB) e foram reenviados em ~40 s depois da volta.
- **O InstaPay falhou de forma segura, mas visível.** A transferência interbancária criada durante a queda terminou `FAILED` por `settlement.timeout` 20 s depois. O dinheiro não ficou preso, mas o usuário viu a transferência falhar.
- **A plataforma não avisou ninguém.** Nenhum alerta disparou para o Kafka fora nem para as transferências falhando. Esse é o principal problema encontrado.

## Impacto

| Quem | O quê | Quanto |
|---|---|---|
| Clientes do InstaPay (Pix interbancário) | transferência recusada por timeout de liquidação | todas as interbancárias criadas na janela; na simulação, 1 de 1 |
| Clientes do FraudGuard | nenhum na decisão (o SLI do servidor ficou em 0% de 5xx e p99 de 25–85 ms) | o k6 viu **1,73% de falhas (374/21.548)** que o SLI do servidor não enxerga, ver "O que não sabemos" |
| SLOs | nenhum page de disponibilidade | — |

## Linha do tempo

| Hora | Evento |
|---|---|
| 04:34:38 | linha de base: FraudGuard com 0% de erro, p99 de 34 ms, spool vazio |
| 04:35:24 | transferência interbancária A criada (`PENDING`), concluída em 2 s (`COMPLETED`) |
| **04:35:25** | **Kafka fora** (pod-failure) |
| 04:35:45 | transferência interbancária B criada (`PENDING`) |
| 04:36:05 | B termina `FAILED` (`settlement.timeout`). FraudGuard: 1.005 publicações falhas/min, spool em 143 KB, 0% de erro |
| 04:36:05–04:38:30 | FraudGuard estável: p99 de 25 ms, spool crescendo até 1,27 MB, ~2.300 publicações falhas/min |
| 04:38:30 | `AlertmanagerClusterCrashlooping` (critical): o próprio Alertmanager reiniciando no nó apertado |
| **04:38:32** | **Kafka volta** |
| 04:39:14 | spool drenado (0 bytes); o KEDA escala o stream-processor de 1 para 2 pelo lag de `transactions` |
| 04:39:39 | publicações falhas = 0; FraudGuard com p99 de 0,2–0,3 s por ~3 min (reprocessamento), depois normal |

Durante todo o intervalo, nenhum alerta dizia "Kafka fora" ou "transferências falhando".

## Causas

1. **Não há SLI de negócio para o InstaPay.** O SLO de disponibilidade mede 5xx do HTTP. A transferência interbancária é aceita com 201 e falha de forma assíncrona (`FAILED` no estado), então o SLI não a vê. O sistema "estava verde" enquanto o produto falhava.
2. **Não há alerta de saúde do broker.** O Kafka não exporta métricas para o Prometheus (no kind não há kafka-exporter; em EKS o MSK teria CloudWatch e Open Monitoring, mas sem regra). A plataforma só via sintomas indiretos.
3. **A hipótese (b) estava errada sobre o InstaPay.** A expectativa era um outbox com retentativa. O serviço tem um prazo de liquidação de 20 s, o que é correto para Pix (o usuário não pode esperar indefinidamente). Isso estava no código, mas não na documentação da plataforma.

## O que funcionou

- O **spool em disco do FraudGuard** (ADR-0002 do FraudGuard) funcionou como projetado. O `tmpSizeLimit` de 128 Mi da lib, dimensionado para isso, teve folga de ~100×.
- O **KEDA** escalou pelo lag acumulado na volta do broker, sem intervenção.
- A **liquidação com prazo** do InstaPay falhou rápido e de forma limpa: nada ficou pendente indefinidamente.

## O que não sabemos

- **As 374 falhas vistas pelo k6 no FraudGuard.** O servidor não registrou 5xx e nenhum pod reiniciou. As hipóteses são reset na borda (Envoy) ou timeout de cliente durante o reprocessamento. A borda não tem métricas no Prometheus hoje, então não deu para fechar a causa. Isso é um ponto cego: o SLO mede no servidor, e o usuário mede na borda.

## Itens de ação

| # | Ação | Tipo | Dono | Prazo |
|---|---|---|---|---|
| 1 | SLI de negócio do InstaPay: `transfers_completed / transfers_finished` por tipo, com SLO de 99% e burn rate (Sloth) | detectar | plataforma + time InstaPay | 2 semanas |
| 2 | Alerta de broker indisponível: kafka-exporter no kind; MSK Open Monitoring + regra `kafka_brokers < 3` em EKS | detectar | plataforma | 1 semana |
| 3 | Métricas do Envoy Gateway no Prometheus e um SLI de borda (5xx e latência por rota) ao lado do SLI do servidor | detectar | plataforma | 2 semanas |
| 4 | Documentar no catálogo da plataforma o prazo de liquidação de 20 s e o comportamento sem broker (`docs/architecture.md` §1) | entender | plataforma | feito neste postmortem |
| 5 | Calibrar o breaker do FraudGuard pelo volume por pod (`breakerMinCalls` relativo ao RPS por pod ou janela por contagem). Achado do experimento 02, mesma causa: comportamento que só aparece com várias réplicas | mitigar | time FraudGuard | 2 semanas |
| 6 | Repetir o experimento 01 com HPA mínimo 1 para medir o custo real do perfil de laptop | aprender | plataforma | próximo game day |
