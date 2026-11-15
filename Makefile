.PHONY: up down smoke tools
up:     ## sobe cluster, registry e borda (idempotente)
	scripts/up.sh
smoke:  ## teste ponta a ponta da borda
	scripts/smoke.sh
tools:  ## baixa kind/kubectl/helm pinados em .bin
	scripts/tools.sh
down:   ## destrói cluster e registry
	-.bin/kind delete cluster --name platformops
	-docker rm -f kind-registry
