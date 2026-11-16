mock_provider "aws" {
  mock_data "aws_caller_identity" { defaults = { account_id = "123456789012" } }
  mock_data "aws_region" { defaults = { region = "us-east-1" } }
  mock_resource "aws_kms_key" { defaults = { arn = "arn:aws:kms:us-east-1:123456789012:key/test" } }
  mock_resource "aws_msk_configuration" { defaults = { arn = "arn:aws:kafka:us-east-1:123456789012:configuration/test/x", latest_revision = 1 } }
}
variables {
  name                      = "platformops-test"
  vpc_id                    = "vpc-123"
  data_subnet_ids           = ["subnet-a", "subnet-b", "subnet-c"]
  client_security_group_ids = ["sg-nodes"]
}
run "msk_cifrado_e_com_iam" {
  command = apply
  assert {
    condition     = aws_msk_cluster.this.encryption_info[0].encryption_in_transit[0].client_broker == "TLS"
    error_message = "cliente-broker só TLS"
  }
  assert {
    condition     = aws_msk_cluster.this.client_authentication[0].sasl[0].iam && aws_msk_cluster.this.client_authentication[0].unauthenticated == false
    error_message = "autenticação IAM, sem acesso anônimo"
  }
  assert {
    condition     = strcontains(aws_msk_configuration.this.server_properties, "min.insync.replicas=2")
    error_message = "min.insync.replicas=2 (RF 3) para não perder escrita confirmada"
  }
}
