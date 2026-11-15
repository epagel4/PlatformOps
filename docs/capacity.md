# Capacidade: requests, limits e escala calibrados por medição

Ambiente: kind em Docker Desktop com 7,75 GiB e 8 vCPU (Apple Silicon). O k6 roda no mesmo host, então as latências servem para comparação entre rodadas, não como número absoluto.

## InstaPay (Fase 3, 2026-11-15)

Carga: `loadtest/k6/payment-calibration.js` com 100 transferências/s por 60 s, via Gateway (HTTPS). Amostras de `kubectl top` a cada 12 s.

Resultado: **98,9 req/s, 0 erros em 5.987 requisições**, mediana 7,6 ms, p90 62,6 ms, p95 254 ms, máximo 905 ms (os primeiros segundos incluem o warm-up do JIT).

| Componente | Repouso | Sob carga (~33 req/s por pod, 3 pods) | Request → limit adotado |
|---|---|---|---|
| payment-service | 20–30m / 250–280Mi | 230–330m / 300–325Mi | 300m / 384Mi → 2 CPU / 512Mi |
| settlement-service | 10–26m / 220Mi | ~10–26m / 220Mi (transferência interna não passa pelo settlement) | 50m / 256Mi → 1 CPU / 512Mi |
| Postgres (CNPG) | 16m / 133Mi | até 432m / 190Mi | 100m / 192Mi → 1 CPU / 384Mi |
| Valkey | 2–3m / 7Mi | 3m / 7Mi | 10m / 32Mi → 500m / 96Mi |

Critérios:

- **O request de CPU é o consumo sustentado na carga de projeto por pod.** O HPA mede utilização *relativa ao request*. Com o default anterior de 100m, 300m de uso viravam 300%, e o HPA ia direto ao máximo sem escalar de forma gradual.
- **O request de memória fica acima do pico de RSS observado** (325Mi → 384Mi). O limit de 512Mi com `MaxRAMPercentage=70` dá cerca de 358 MB de heap máximo.
- **O limit de CPU é alto de propósito** (2 cores). A política de admissão (Fase 6) exige limits, mas um limit justo estrangula o JIT no startup e infla o p99 por CFS throttling.

## Lições da Fase 3 (encontradas nos testes, já corrigidas)

1. **Pico de CPU do JIT dispara o HPA a cada deploy.** O primeiro deploy foi a 3 réplicas sem carga nenhuma. Correção: `behavior.scaleUp.stabilizationWindowSeconds: 60` na lib. O HPA passa a usar a menor recomendação da janela e ignora picos com menos de 1 min.
2. **Mudar `resources` de um Cluster CNPG reinicia o primário.** Com 1 instância (local), isso causa indisponibilidade do banco. Em prod é RDS Multi-AZ. Localmente o efeito é aceito, mas fica registrado aqui.
3. **Smart shutdown do Postgres segura o banco por até 3 min.** Ao reiniciar o primário, o CNPG recusa conexões novas (`the database system is shutting down`) enquanto espera as sessões abertas, ou seja, o pool Hikari das réplicas antigas, por até `smartShutdownTimeout` (default 180 s). Correção: `smartShutdownTimeout: 10` no template local.
4. **App que sobe sem banco crasha e cai no CrashLoopBackOff.** O Flyway tem `connect-retries=0` por default. Com retries, o backoff padrão dobra até 120 s e a próxima tentativa passa da `startupProbe` (180 s). Correção: `SPRING_FLYWAY_CONNECT_RETRIES=10` com `..._INTERVAL=10`.

   | Teste: matar o Postgres e reiniciar os apps ao mesmo tempo | Rollout | Restarts | Banco indisponível |
   |---|---|---|---|
   | Antes | 244 s | 1 por pod (exit 137, morto pela startupProbe) | ~3 min |
   | Depois | **42 s** | **0** | ~20 s |
