# ADR-0001: GitOps com Argo CD, monorepo e promoção por pull request

- Status: Aceito
- Data: 2026-11-15

## Contexto

A plataforma precisa de deploy declarativo, auditável e reversível para 15 serviços em 3 ambientes. A promoção entre ambientes precisa ser revisável, e o canary precisa de rollback automático. O enunciado aceita "repositórios (ou pastas)".

## Decisão

1. **Argo CD** é o agente de reconciliação.
   - Ele traz o Argo Rollouts no mesmo ecossistema, com UI de diff e sync waves para ordenar CRDs → operadores → apps.
   - O Flux foi descartado: ele também atende, mas o Rollouts, que é obrigatório, integra melhor com o Argo e a UI ajuda na demonstração.
2. **App-of-apps + ApplicationSet.** Uma `Application` raiz (`environments/bootstrap`) cria:
   - as Applications dos addons, em sync waves;
   - um `ApplicationSet` com gerador matrix (ambiente × projeto) que aponta para `platform/helm/apps/<projeto>` com `environments/<env>/<projeto>.yaml`.
3. **Monorepo com separação por pasta**, não por repositório.
   - Os manifestos de ambiente ficam em `environments/`. Mudança de código de plataforma (`platform/`) e mudança de estado desejado (`environments/`) chegam em commits e PRs separados. O `CODEOWNERS` exige revisão em `environments/prod/`.
   - Repositórios separados seriam a escolha certa com equipes distintas. Para um único dono, eles só multiplicam a configuração de CI e de acessos.
4. **Promoção por PR.**
   - O CI dos serviços abre um PR que altera só a tag (digest) em `environments/dev/`. Esse PR faz auto-merge.
   - Um workflow `promote` copia o digest validado de dev para staging, e de staging para prod, em um PR com revisão humana.
   - Em nenhum caso alguém executa `kubectl apply` manual.
5. **Imagens por digest** nos values (`image.digest`), não por tag mutável. Isso também é exigido pela verificação Cosign no Kyverno.
6. **Self-heal e prune ligados** em dev e staging. Em prod, `prune` fica manual.

## Consequências

- O Argo precisa de um Git acessível pelo cluster. Veja a Q4 em `docs/architecture.md`.
- Rollback de configuração = `git revert`. Rollback de versão em canary = Argo Rollouts, sem commit. Essa assimetria é intencional e fica documentada no runbook.
- Drift manual no cluster é revertido pelo self-heal. Uma mudança emergencial também precisa passar pelo Git.
