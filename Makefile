export HELM_PLUGINS := $(CURDIR)/.bin/helm-plugins
HELM := .bin/helm
P ?= instapay

.PHONY: up down smoke smoke-apps tools images test slo policies demo-admission demo-canary demo-burn
up:      ## sobe tudo: cluster, addons, imagens, Argo CD e apps (idempotente). PROFILE=full inclui o TenantHub
	scripts/up.sh
smoke:   ## teste ponta a ponta da borda
	scripts/smoke.sh
smoke-apps: ## fluxos reais dos projetos pelo Gateway + traces no Tempo
	scripts/smoke-apps.sh
demo-admission: ## Fase 6: imagem não assinada, root, sem limits e tag mutável são negados; a assinada entra
	scripts/demo-admission.sh
demo-canary: ## Fase 7: release ruim (scripts/faulty-release.sh) → canary 10% → análise → rollback automático
	scripts/demo-canary.sh
demo-burn: ## Fase 8: k6 acima da capacidade → alerta de burn rate com runbook
	scripts/demo-burn.sh
tools:   ## baixa kind/kubectl/helm/helm-unittest pinados em .bin
	scripts/tools.sh
images:  ## build Jib multi-arch de um projeto e grava environments/dev/<p>/images.yaml: make images P=instapay
	scripts/images.sh $(P)
test: tools  ## testes unitários da lib + lint de cada chart com os values de cada ambiente
	$(HELM) dependency build platform/helm/spring-boot-lib-tests >/dev/null
	$(HELM) unittest platform/helm/spring-boot-lib-tests
	@for d in environments/*/*/values.yaml; do e=$$(dirname $$d); c=platform/helm/apps/$$(basename $$e); \
	  $(HELM) dependency build $$c >/dev/null; \
	  $(HELM) lint --strict $$c -f $$d -f $$e/images.yaml >/dev/null || { $(HELM) lint --strict $$c -f $$d -f $$e/images.yaml; exit 1; }; \
	  echo "lint ok: $$e"; done
slo:     ## gera as PrometheusRules (multi-window multi-burn-rate) a partir das specs Sloth
	.bin/sloth generate -i platform/observability/slo/specs -o platform/observability/slo/rules
policies: ## testes das políticas Kyverno + render de todo chart × ambiente contra schema e políticas
	.bin/kyverno test platform/policies/tests
	scripts/render-check.sh
down:    ## destrói cluster e registry
	-.bin/kind delete cluster --name platformops
	-docker rm -f kind-registry
