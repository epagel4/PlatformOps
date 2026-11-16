# Composição inteira de prod com providers mockados: o "plan" que o CI consegue rodar sem conta AWS (Q2).
mock_provider "aws" {
  mock_data "aws_caller_identity" { defaults = { account_id = "123456789012" } }
  mock_data "aws_region" { defaults = { region = "us-east-1" } }
  mock_data "aws_partition" { defaults = { partition = "aws" } }
  mock_resource "aws_cloudwatch_log_group" { defaults = { arn = "arn:aws:logs:us-east-1:123456789012:log-group:x" } }
  mock_resource "aws_iam_role" { defaults = { arn = "arn:aws:iam::123456789012:role/x", name = "x" } }
  mock_resource "aws_kms_key" { defaults = { arn = "arn:aws:kms:us-east-1:123456789012:key/x" } }
  mock_resource "aws_launch_template" { defaults = { id = "lt-0123456789abcdef0", latest_version = 1 } }
  mock_resource "aws_iam_openid_connect_provider" { defaults = { arn = "arn:aws:iam::123456789012:oidc-provider/x" } }
  mock_resource "aws_eks_cluster" {
    defaults = {
      identity   = [{ oidc = [{ issuer = "https://oidc.eks.us-east-1.amazonaws.com/id/TEST" }] }]
    }
  }
  mock_resource "aws_secretsmanager_secret" { defaults = { arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:x" } }
  mock_resource "aws_msk_configuration" { defaults = { arn = "arn:aws:kafka:us-east-1:123456789012:configuration/x/y", latest_revision = 1 } }
  mock_resource "aws_msk_cluster" { defaults = { arn = "arn:aws:kafka:us-east-1:123456789012:cluster/platformops-prod/1111-2222" } }
  mock_resource "aws_s3_bucket" { defaults = { arn = "arn:aws:s3:::platformops-prod-tenanthub-attachments" } }
  mock_resource "aws_db_instance" { defaults = { master_user_secret = [{ secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:rds!x", kms_key_id = "k", secret_status = "active" }] } }
}
mock_provider "tls" {
  mock_data "tls_certificate" { defaults = { certificates = [{ sha1_fingerprint = "9e99a48a9960b14926bb7f3b02e22da2b0ab7280" }] } }
}
mock_provider "random" {
  mock_resource "random_password" { defaults = { result = "mockmockmockmockmockmockmockmockmockmockmockmock" } }
}

run "prod_completo" {
  command = apply
  assert {
    condition     = length(module.rds) == 3 && alltrue([for m in module.rds : m.endpoint != null])
    error_message = "um RDS por projeto"
  }
  assert {
    condition     = length(module.network.private_subnet_ids) == 3
    error_message = "3 AZs"
  }
  assert {
    condition     = length(module.iam.role_arns) == 6
    error_message = "6 roles IRSA (ESO + 5 serviços com acesso AWS)"
  }
  assert {
    condition     = output.data_subnets_cidr == "10.40.32.0/19"
    error_message = "CIDR de dados diferente do liberado nas NetworkPolicies de environments/prod"
  }
}
