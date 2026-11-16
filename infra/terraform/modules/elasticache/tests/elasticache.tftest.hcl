mock_provider "aws" {
  mock_data "aws_caller_identity" { defaults = { account_id = "123456789012" } }
  mock_data "aws_region" { defaults = { region = "us-east-1" } }
  mock_resource "aws_kms_key" { defaults = { arn = "arn:aws:kms:us-east-1:123456789012:key/test" } }
  mock_resource "aws_secretsmanager_secret" { defaults = { arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:x" } }
}
mock_provider "random" {
  mock_resource "random_password" { defaults = { result = "mockmockmockmockmockmockmockmockmockmockmockmock" } }
}
variables {
  name                      = "platformops-test-instapay"
  vpc_id                    = "vpc-123"
  data_subnet_ids           = ["subnet-a", "subnet-b", "subnet-c"]
  client_security_group_ids = ["sg-nodes"]
}
run "cache_cifrado_e_com_failover" {
  command = apply
  assert {
    condition     = aws_elasticache_replication_group.this.transit_encryption_enabled && aws_elasticache_replication_group.this.at_rest_encryption_enabled
    error_message = "TLS e cifra at rest obrigatórios"
  }
  assert {
    condition     = aws_elasticache_replication_group.this.automatic_failover_enabled && aws_elasticache_replication_group.this.multi_az_enabled
    error_message = "failover automático Multi-AZ"
  }
  assert {
    condition     = aws_secretsmanager_secret.auth.name == "platformops/test/instapay/cache"
    error_message = "o token de AUTH precisa ficar no prefixo platformops/<env>/ que o ESO pode ler"
  }
}
run "rejeita_sem_replica" {
  command = plan
  variables { replicas = 0 }
  expect_failures = [var.replicas]
}
