export HELM_PLUGINS := $(CURDIR)/.bin/helm-plugins
HELM := .bin/helm
P ?= instapay

.PHONY: up down smoke tools images test slo policies
up:      ## sobe tudo: cluster, addons, imagens, Argo CD e apps (idempotente). PROFILE=full inclui o ShopFlow
	scripts/up.sh
smoke:   ## teste ponta a ponta da borda
	scripts/smoke.sh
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
