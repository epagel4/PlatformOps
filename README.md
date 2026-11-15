# PlatformOps

Plataforma de execução (Kubernetes, GitOps, observabilidade, SLOs e supply chain) para os serviços de InstaPay, ShopFlow, TenantHub e FraudGuard.

- Arquitetura e decisões em aberto: [docs/architecture.md](docs/architecture.md)
- ADRs: [docs/adr/](docs/adr/)

## Subir localmente

Pré-requisitos: Docker, `make`, `curl`. `kind`, `kubectl` e `helm` são baixados em versões pinadas (com sha256) para `.bin/`.

```bash
make up      # cluster kind (1 control-plane + 2 workers), registry localhost:5001, cert-manager, Envoy Gateway, CA local
make smoke   # imagem do registry local → HTTPRoute → HTTPS validado pela CA; HTTP→301; host sem rota → 404
make images P=instapay   # Jib multi-arch (amd64+arm64) sobre distroless, a partir de ../instapay
make deploy P=instapay   # chart do projeto + Postgres CNPG + Valkey; https://payment.platformops.localhost
scripts/check-correlation.sh   # mesmo traceId no Tempo, no Loki e nos exemplars do Prometheus
make test    # helm unittest da library chart + helm lint --strict dos charts
make down
```

Serviços ficam em `https://<nome>.platformops.localhost`; Grafana em https://grafana.platformops.localhost. Para o navegador confiar, importe `.certs/platformops-ca.crt`.

| Fase | Status |
|---|---|
| 1. Arquitetura, estrutura e ADRs | feito |
| 2. Cluster kind reprodutível, registry local, Gateway API + cert-manager | feito |
| 3. Library chart Helm, deploy do InstaPay, helm unittest, calibração ([capacity](docs/capacity.md)) | feito |
| 4. Observabilidade: Prometheus, Loki, Tempo, OTel Collector, dashboards RED/USE ([observability](docs/observability.md)) | feito |

![Plataforma](docs/img/architecture-1.svg)
