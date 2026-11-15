export HELM_PLUGINS := $(CURDIR)/.bin/helm-plugins
HELM := .bin/helm
P ?= instapay

.PHONY: up down smoke tools images deploy test
up:      ## sobe cluster, registry, borda e dados compartilhados (idempotente)
	scripts/up.sh
smoke:   ## teste ponta a ponta da borda
	scripts/smoke.sh
tools:   ## baixa kind/kubectl/helm/helm-unittest pinados em .bin
	scripts/tools.sh
images:  ## build Jib multi-arch dos serviços de um projeto: make images P=instapay
	scripts/images.sh $(P)
deploy:  ## helm upgrade do projeto (provisório até o Argo CD, Fase 5): make deploy P=instapay
	scripts/deploy.sh $(P)
# shortcut: tags fixas dos serviços do instapay no lint; generalizar (values por projeto) quando entrarem os outros charts na Fase 5.
test: tools  ## lint e testes unitários dos charts
	$(HELM) dependency build platform/helm/spring-boot-lib-tests >/dev/null
	$(HELM) unittest platform/helm/spring-boot-lib-tests
	@for c in platform/helm/apps/*/; do $(HELM) dependency build $$c >/dev/null && $(HELM) lint --strict $$c \
	  --set services.payment-service.image.tag=lint,services.settlement-service.image.tag=lint || exit 1; done
down:    ## destrói cluster e registry
	-.bin/kind delete cluster --name platformops
	-docker rm -f kind-registry
