# Cadeia de suprimentos

```
código do serviço ─► Jib (distroless nonroot, multi-arch, reproduzível) ─► registry
                                   │
                                   ▼
                       Syft: SBOM SPDX ─► Trivy: gate HIGH/CRITICAL corrigível
                                   │
                                   ▼
                  Cosign: assinatura + atestação do SBOM ─► digest em environments/dev/<p>/images.yaml
                                   │
                                   ▼
                     Kyverno no admission: sem assinatura/SBOM válido, o pod não entra
```

| Etapa | Local (`make up` / `make images`) | CI (`.github/workflows/images.yml`) |
|---|---|---|
| Build | Jib via init script, registry `localhost:5001` (= `kind-registry:5000` no cluster) | Jib direto no GHCR |
| Base | `gcr.io/distroless/java21-debian13:nonroot` pinada pelo digest do índice | igual |
| SBOM | Syft → `.build/sbom/*.spdx.json` | Syft → artefato do workflow |
| Scan | Trivy no SBOM, falha em HIGH/CRITICAL com correção | igual |
| Assinatura | Cosign com chave da máquina (`.certs/cosign.key`), offline (sem Rekor) | Cosign keyless (OIDC do Actions → Fulcio, registro no Rekor) |
| Verificação | Kyverno `verify-images-local` | Kyverno `verify-images-ci` (identidade do workflow) |

## Reprodutibilidade

O Jib gera a mesma imagem para o mesmo código, sem timestamps nem dependência do daemon Docker. Isso foi medido na Fase 5: depois de `make down` (registry apagado) e `make up`, os 7 digests saíram idênticos aos da build anterior. É isso que permite o Git guardar digests: quem rebuilda o mesmo commit obtém exatamente a imagem referenciada.

## Gate de vulnerabilidades e baseline

Primeiro scan (2026-11-15), com HIGH/CRITICAL que já têm correção publicada:

| Projeto | Serviço | CRITICAL | HIGH |
|---|---|---|---|
| InstaPay | payment-service | 8 | 11 |
| InstaPay | settlement-service | 7 | 10 |
| TenantHub | auth-server, core-service, gateway | 2 cada | 0 |
| FraudGuard | decision-service | 8 | 12 |
| FraudGuard | stream-processor | 8 | 11 |

Parte das correções exige mudar de major. A CVE CRITICAL do `spring-webmvc` só tem correção no Spring Framework 7, ou seja, no Boot 4. Isso não cabe num upgrade de patch nos repositórios dos serviços.

Decisão: **baseline com prazo**, em `platform/supply-chain/exceptions/<projeto>.trivyignore.yaml`.
- Cada CVE conhecida tem uma justificativa (pacote, versão instalada → versão corrigida, serviços afetados) e um `expired_at: 2026-12-15`.
- **Toda CVE nova bloqueia na hora.** Uma CVE do baseline volta a bloquear quando expira, então o débito não fica invisível.
- O débito real é atualizar as dependências nos repositórios dos serviços. Fica registrado como pendência, e não como "resolvido".

## Demonstração: imagem não assinada é rejeitada

`make demo-unsigned` faz o build de uma imagem válida em tudo (non-root, com limits, digest no registry permitido), mas sem assinatura, e tenta criá-la no namespace `instapay`. A saída esperada é a negação do Kyverno, que aparece em `docs/img/` e no README.
