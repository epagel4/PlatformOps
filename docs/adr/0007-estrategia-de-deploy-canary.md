# ADR-0007: Estratégia de deploy: canary com Argo Rollouts e análise automática

- Status: Aceito
- Data: 2026-11-15

## Contexto

O enunciado pede canary 10 → 50 → 100% com rollback automático por taxa de erro e p99.

A borda é Gateway API (ADR-0004). Sem um traffic router, o canary do Rollouts divide o tráfego pela proporção de réplicas. Com 2 réplicas, "10%" vira 50%, e isso não é o canary pedido.

## Decisão

1. **Argo Rollouts com o plugin `gatewayAPI`** (rollouts-plugin-trafficrouter-gatewayapi v0.17.0, sha256 pinado nos values do chart). O Rollouts ajusta os pesos dos dois `backendRefs` (stable e canary) do HTTPRoute do serviço. O peso é exato, independente do número de pods.
2. **A lib troca `Deployment` por `Rollout`** quando `rollout.enabled: true`:
   - O pod template, os probes, o securityContext, o HPA (`scaleTargetRef` no Rollout) e o PDB são os mesmos.
   - O Service `<svc>-canary` é criado ao lado.
   - Passos default: `setWeight 10 → pausa 90 s → 50 → pausa 90 s → 100`.
3. **Análise em background** a partir do primeiro passo, com `ClusterAnalysisTemplate canary-health` (`platform/rollouts/analysis.yaml`):
   - `error-rate` = 5xx/total **só dos pods da revisão nova**, limite 2%;
   - `p99-latency`, limite 500 ms;
   - medição a cada 30 s, e `failureLimit: 1`, ou seja, 2 medições ruins abortam.
   - O recorte por revisão usa o label `rollouts-pod-template-hash`. O ServiceMonitor da lib o copia para as séries (`podTargetLabels`). Sem isso, a análise mediria a média de stable + canary, e 10% de tráfego ruim diluído quase nunca passaria do limite.
4. **Abort = rollback sem humano.** O peso volta 100% para a stable, os pods do canary são escalados a zero e o Rollout fica `Degraded`. O Git continua apontando para a versão ruim até alguém fazer o `git revert`. O runbook manda fazer isso, e a demo faz automaticamente. A assimetria é intencional (ADR-0001): o Rollouts protege o tráfego em segundos, e o Git é a trilha de auditoria.
5. **O Argo CD ignora os pesos do HTTPRoute** (`ignoreDifferences` + `RespectIgnoreDifferences`). Sem isso, o self-heal desfaria o canary a cada reconciliação.

## Consequências

- Só o `payment-service` usa canary hoje. Os outros serviços ligam com uma linha de values quando tiverem o mesmo nível de métrica.
- A análise depende do Prometheus. Se ele cair durante um canary, a medição dá erro e o Rollouts aborta: falha fechado.
- Limites absolutos (2%, 500 ms) e não relativos à stable: são simples de entender e alinhados aos SLOs. A desvantagem é que uma regressão de 300 ms para 450 ms passa. Uma comparação com a stable (Kayenta-like) fica como evolução.
