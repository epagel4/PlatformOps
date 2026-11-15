# ADR-0004: borda com Gateway API (Envoy Gateway) no lugar do ingress-nginx

- Status: Aceito
- Data: 2026-11-15

## Contexto

O enunciado pedia ingress-nginx. Esse projeto foi aposentado em março de 2026 e arquivado depois do release final, a v1.15.1. Desde então ele não recebe correções de segurança. Uma plataforma que se propõe a ir para produção não deveria nascer com a borda sem patches. O projeto Kubernetes indica a Gateway API como sucessora.

## Decisão

- **Envoy Gateway** (`v1.9.3`, linha de patch madura; a `v1.10.0` tinha 9 dias) implementa a Gateway API.
- **Um `Gateway` compartilhado** (`envoy-gateway-system/platform`) com listener HTTPS `*.platformops.localhost` e listener HTTP que só redireciona com 301.
- **TLS pelo cert-manager gateway-shim**: a anotação `cert-manager.io/cluster-issuer` no Gateway gera o certificado wildcard.
  - Local: uma CA própria (`platformops-ca`). O `make up` exporta essa CA para `.certs/`.
  - EKS: um ClusterIssuer ACME com DNS-01 via Route53.
- **Exposição controlada**: o listener HTTPS só aceita `HTTPRoute` de namespaces com o label `platformops.io/gateway=true`. Publicar um serviço na borda é uma decisão explícita, que passa por revisão no GitOps.
- **kind**: o Service do Envoy é NodePort, com portas fixas 30080 e 30443. O kind mapeia essas portas para `127.0.0.1:80/443`, e só no loopback. Em EKS, o mesmo `EnvoyProxy` passa a ser `LoadBalancer` (NLB).
- **Canary (Fase 7)**: o Argo Rollouts faz o traffic split pelo plugin `rollouts-plugin-trafficrouter-gatewayapi`, ajustando os pesos no `HTTPRoute`.

## Consequências

- `externalTrafficPolicy` precisou ser `Cluster`. Com o default `Local` do Envoy Gateway, o tráfego que entra pelo nó control-plane é descartado quando o Envoy roda em outro nó: o sintoma é timeout, sem resposta. Em EKS com NLB em modo IP, voltar para `Local` preserva o IP do cliente.
- O `*.localhost` resolve para loopback no curl e nos navegadores, sem DNS externo, o que preserva o "clone em máquina limpa". Para o navegador confiar no TLS, é preciso importar `.certs/platformops-ca.crt`.
- Quem conhece as anotações do ingress-nginx precisa aprender `HTTPRoute`. O `ingress2gateway` converte manifestos legados, se algum aparecer.
