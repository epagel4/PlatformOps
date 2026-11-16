# ADR-0005: Segredos com External Secrets Operator

- Status: Aceito
- Data: 2026-11-15

## Contexto

Os projetos precisam de segredos que não podem ir para o Git:
- TenantHub: KEKs de cifra, segredo do client do gateway, senha do papel da aplicação, chaves S3.
- FraudGuard: token da API de administração de regras.
- Plataforma: senha do Grafana.

Em prod, a fonte natural é o AWS Secrets Manager (rotação e auditoria via CloudTrail). Localmente não há AWS, e o LocalStack exige token (Q2).

As opções eram:
- **Sealed Secrets:** o segredo cifrado fica no Git, e cada cluster tem a sua chave. Isso amarra o conteúdo do Git ao cluster: recriar o kind invalida todo segredo selado, e o `make up` do zero quebraria.
- **External Secrets Operator (ESO):** o Git só guarda a *referência* (`remoteKey`), e o valor fica no store.
- **SOPS + plugin do Argo:** exige chave KMS/age e plugin no repo-server.

## Decisão

1. **ESO** com um único `ClusterSecretStore` chamado `platform`. Todo ExternalSecret dos projetos aponta para ele pelo nome.
2. **Local:** o store usa o provider `kubernetes`, lendo do namespace `secrets-vault`.
   - O `make up` semeia esse namespace uma vez, com valores aleatórios gerados na máquina (`openssl rand`).
   - Só a ServiceAccount `vault-reader` do ESO pode ler esse namespace (Role com `get/list/watch`).
3. **EKS:** o mesmo `ClusterSecretStore platform` usa `provider.aws` (SecretsManager) com IRSA. A role IAM só tem `secretsmanager:GetSecretValue` em `arn:...:secret:platformops/<env>/*` (`infra/terraform/modules/iam`). Os values de staging e prod já usam esses `remoteKey`.
4. **Segredos que o operador de dados gera** (`<projeto>-pg-app` do CNPG) ficam como estão. Em prod, os mesmos nomes de Secret vêm de ExternalSecrets do RDS, então os Deployments não mudam entre ambientes.
5. **A lib renderiza** `externalSecrets: { <nome do Secret>: { remoteKey, template? } }`, com `sync-wave: -1`. O Secret existe antes do Deployment.

## Consequências

- Recriar o cluster gera segredos novos. Isso é aceitável em dev, mas o banco também é recriado junto, então nada fica órfão.
- O valor nunca aparece no Git, no Argo (o Secret não é recurso gerenciado por ele, só o ExternalSecret) nem nos logs do `make up`.
- Trocar o provider é uma mudança de um objeto (`platform/addons/secrets/cluster-secret-store.yaml`). Ela foi validada no render, não contra uma conta AWS real.
- Atalho conhecido: o `secrets-vault` local não tem cifra além da do etcd do kind, que não tem encryption at rest. Em EKS, o envelope encryption com KMS é ligado no módulo `eks`.
