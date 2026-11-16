# Experimentos de caos

Ferramenta: Chaos Mesh 2.8.8, instalado sob demanda (`scripts/chaos.sh` instala se faltar; não faz parte do `make up`).

Cada execução segue o mesmo roteiro: carga k6 constante, 4 amostras antes, caos, 9 amostras durante e 6 depois. As amostras são a taxa de 5xx e o p99 no servidor, que são os SLIs do SLO, mais os pods prontos. As saídas brutas estão em `docs/evidence/chaos-*.txt`.

| # | Experimento | Hipótese | Resultado | Veredito |
|---|---|---|---|---|
| 01 | `PodChaos` pod-kill (SIGKILL) em 1 pod do payment-service, 20 transferências/s | Com HPA mínimo de 1, matar o pod derruba as transferências até o substituto subir; com ≥ 2 réplicas, erro < 1% | O HPA estava em 3 réplicas (efeito do teste de burn anterior). **0 erros em 7.168 requisições**; o p99 no servidor caiu de 1–5 s (fila residual do burn) para 40–290 ms | Confirmada para ≥ 2 réplicas. O cenário de 1 réplica **não foi exercitado**: repetir com o HPA em 1 |
| 02 | `NetworkChaos` +200 ms (±50) no Valkey do FraudGuard, 50 decisões/s | O breaker (timeout de 5 ms) abre, a lista de bloqueio vem do cache local, o p99 fica < 50 ms e não há 5xx | **1ª tentativa sem efeito**: o Chaos Mesh reportou `Injected`, mas o filtro era pelo IP do pod do Valkey, e o cliente fala com o IP do Service (o DNAT do kube-proxy acontece fora do netns do pod). Corrigido aplicando o atraso na saída do pod do Valkey. **2ª:** chamadas ok ao Valkey de ~2.900/min para ~0; timeouts de ~20/min para ~3.000/min; **0 erros em 17.982 decisões**; p99 no servidor de 25 ms na maior parte, com picos de 85–170 ms | Parcialmente confirmada: o serviço degradou sem erro. Mas **o breaker nunca abriu** (`fraudguard_redis_circuit` = 0): ele exige 50 chamadas na janela de 1 s, e com o HPA a 3 pods cada um recebe ~17/s. Cada decisão pagou o timeout de 5 ms |
| 03 | `PodChaos` pod-failure no Kafka compartilhado por 3 min (**game day**) | (a) o FraudGuard decide normalmente e manda os eventos ao spool em disco; (b) a transferência interbancária fica pendente e conclui depois; (c) nenhum page de disponibilidade | (a) **sim**: 0 respostas 5xx, spool até 1,27 MB, drenado em ~40 s depois da volta; o KEDA escalou o stream-processor de 1 para 2 pelo lag. (b) **não**: a transferência criada com o Kafka fora terminou `FAILED` (`settlement.timeout`, 20 s); a criada antes concluiu. (c) nenhum page de disponibilidade, **e também nenhum alerta dizendo que o Kafka estava fora** | Ver [postmortem](../postmortems/2026-11-16-gameday-kafka.md) |

## O que mudou por causa dos experimentos

- **Experimento 02:** o manifesto foi corrigido (atraso na origem) e ganhou um comentário explicando a armadilha. Isso vale para qualquer NetworkChaos com `target` em ambiente kube-proxy/iptables.
- **Experimentos 02 e 03:** viraram itens de ação com dono no postmortem: a calibração do breaker do FraudGuard, o SLI de negócio do InstaPay e o alerta de Kafka indisponível.

## Como repetir

```bash
scripts/chaos.sh 01          # ou 02
scripts/gameday-kafka.sh     # 03, com transferências interbancárias em voo e linha do tempo
```
