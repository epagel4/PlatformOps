# Runbook: Kyverno indisponível (pods de projeto não são criados)

**Sintoma:** deploys e scale-ups param; eventos `failed calling webhook "...kyverno..."` nos ReplicaSets/Rollouts.
**Por quê:** as políticas são `failurePolicy: Fail` (falhar fechado, ADR-0006): sem Kyverno, nenhuma imagem é verificada, então nada entra.

1. `kubectl -n kyverno get pods` e `kubectl -n kyverno logs deploy/kyverno-admission-controller --tail=50`.
2. Causas comuns: OOM (subir o limit em `platform/addons/kyverno/values.yaml`); registry inacessível para buscar assinatura (o erro cita a imagem); certificado do webhook expirado (`kubectl -n kyverno rollout restart deploy`).
3. **Não** remova a ValidatingWebhookConfiguration para "destravar": isso desliga a verificação de assinatura. Se for inevitável (incidente maior), registre no postmortem quem, quando e por quanto tempo, e rode `kyverno apply` nos pods criados nesse intervalo depois.
