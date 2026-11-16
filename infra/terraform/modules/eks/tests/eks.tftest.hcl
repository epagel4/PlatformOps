mock_provider "aws" {
  mock_data "aws_caller_identity" { defaults = { account_id = "123456789012" } }
  mock_data "aws_partition" { defaults = { partition = "aws" } }
  mock_resource "aws_iam_role" { defaults = { arn = "arn:aws:iam::123456789012:role/test", name = "test" } }
  mock_resource "aws_kms_key" { defaults = { arn = "arn:aws:kms:us-east-1:123456789012:key/test" } }
  mock_resource "aws_launch_template" { defaults = { id = "lt-0123456789abcdef0", latest_version = 1 } }
  mock_resource "aws_iam_openid_connect_provider" { defaults = { arn = "arn:aws:iam::123456789012:oidc-provider/test" } }
  mock_resource "aws_cloudwatch_log_group" { defaults = { arn = "arn:aws:logs:us-east-1:123456789012:log-group:test" } }
  mock_resource "aws_eks_cluster" {
    defaults = {
      identity = [{ oidc = [{ issuer = "https://oidc.eks.us-east-1.amazonaws.com/id/TEST" }] }]
      arn      = "arn:aws:eks:us-east-1:123456789012:cluster/test"
    }
  }
}
mock_provider "tls" {
  mock_data "tls_certificate" { defaults = { certificates = [{ sha1_fingerprint = "9e99a48a9960b14926bb7f3b02e22da2b0ab7280" }] } }
}

variables {
  name               = "platformops-test"
  vpc_id             = "vpc-123"
  private_subnet_ids = ["subnet-a", "subnet-b", "subnet-c"]
  admin_role_arns    = ["arn:aws:iam::123456789012:role/platform-admin"]
}

run "seguranca_do_cluster" {
  command = apply
  assert {
    condition     = aws_eks_cluster.this.vpc_config[0].endpoint_public_access == false
    error_message = "sem CIDRs autorizados, o endpoint da API deve ser só privado"
  }
  assert {
    condition     = one(aws_eks_cluster.this.encryption_config[0].resources) == "secrets"
    error_message = "Secrets do Kubernetes precisam de envelope encryption com KMS"
  }
  assert {
    condition     = aws_eks_cluster.this.access_config[0].authentication_mode == "API"
    error_message = "acesso deve ser por access entries (sem aws-auth)"
  }
  assert {
    condition     = contains(aws_eks_cluster.this.enabled_cluster_log_types, "audit")
    error_message = "audit log do control plane é obrigatório"
  }
  assert {
    condition     = aws_launch_template.node.metadata_options[0].http_tokens == "required" && aws_launch_template.node.metadata_options[0].http_put_response_hop_limit == 1
    error_message = "IMDSv2 com hop limit 1 nos nós (pods não podem usar a role do nó)"
  }
  assert {
    condition     = aws_eks_node_group.default.ami_type == "AL2023_ARM_64_STANDARD"
    error_message = "nós Graviton (as imagens são multi-arch)"
  }
}

run "endpoint_publico_restrito" {
  command   = plan
  variables { public_access_cidrs = ["203.0.113.0/24"] }
  assert {
    condition     = aws_eks_cluster.this.vpc_config[0].endpoint_public_access == true
    error_message = "com CIDRs autorizados, o endpoint público fica ligado só para eles"
  }
}

run "rejeita_api_aberta_para_internet" {
  command         = plan
  variables { public_access_cidrs = ["0.0.0.0/0"] }
  expect_failures = [var.public_access_cidrs]
}
