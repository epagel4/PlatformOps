mock_provider "aws" {
  mock_data "aws_caller_identity" { defaults = { account_id = "123456789012" } }
  mock_data "aws_region" { defaults = { region = "us-east-1" } }
}
variables {
  name                   = "platformops-prod"
  env                    = "prod"
  oidc_provider_arn      = "arn:aws:iam::123456789012:oidc-provider/oidc.eks.us-east-1.amazonaws.com/id/ABC"
  oidc_issuer            = "oidc.eks.us-east-1.amazonaws.com/id/ABC"
  msk_cluster_arn        = "arn:aws:kafka:us-east-1:123456789012:cluster/platformops-prod/1111-2222"
  attachments_bucket_arn = "arn:aws:s3:::platformops-prod-tenanthub-attachments"
}
run "least_privilege" {
  command = plan
  assert {
    condition = alltrue(flatten([for k, p in aws_iam_role_policy.sa : [
      for s in jsondecode(p.policy).Statement : [for a in s.Action : !strcontains(a, "*")]
    ]]))
    error_message = "nenhuma Action com curinga"
  }
  assert {
    condition     = !strcontains(aws_iam_role_policy.sa["external-secrets/external-secrets"].policy, "platformops/staging")
    error_message = "o ESO de prod não pode ler segredos de staging"
  }
  assert {
    condition     = jsondecode(aws_iam_role.sa["instapay/payment-service"].assume_role_policy).Statement[0].Condition.StringEquals["oidc.eks.us-east-1.amazonaws.com/id/ABC:sub"] == "system:serviceaccount:instapay:payment-service"
    error_message = "trust da role amarrado à ServiceAccount exata"
  }
  assert {
    condition     = !strcontains(aws_iam_role_policy.sa["fraudguard/decision-service"].policy, "topic/platformops-prod/1111-2222/settlement")
    error_message = "o FraudGuard não pode ler os tópicos do InstaPay"
  }
}
run "rejeita_env_desconhecido" {
  command         = plan
  variables { env = "dev" }
  expect_failures = [var.env]
}
