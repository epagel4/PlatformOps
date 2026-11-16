mock_provider "aws" {
  mock_data "aws_caller_identity" { defaults = { account_id = "123456789012" } }
  mock_data "aws_region" { defaults = { region = "us-east-1" } }
  # O provider valida formato de ARN: o mock precisa devolver ARNs plausíveis.
  mock_resource "aws_cloudwatch_log_group" { defaults = { arn = "arn:aws:logs:us-east-1:123456789012:log-group:/vpc/test" } }
  mock_resource "aws_iam_role" { defaults = { arn = "arn:aws:iam::123456789012:role/test" } }
  mock_resource "aws_kms_key" { defaults = { arn = "arn:aws:kms:us-east-1:123456789012:key/test" } }
}

variables {
  name = "platformops-test"
  azs  = ["us-east-1a", "us-east-1b", "us-east-1c"]
}

# apply com mock_provider: nenhuma chamada à AWS; só materializa os valores computados para os asserts.
run "plano_de_subnets" {
  command = apply
  assert {
    condition     = [for s in aws_subnet.data : s.cidr_block] == ["10.40.32.0/21", "10.40.40.0/21", "10.40.48.0/21"]
    error_message = "subnets de dados fora do 10.40.32.0/19 que as NetworkPolicies liberam"
  }
  assert {
    condition     = output.data_subnets_cidr == "10.40.32.0/19"
    error_message = "o agregado das subnets de dados precisa ser 10.40.32.0/19"
  }
  assert {
    condition     = alltrue([for s in aws_subnet.public : s.map_public_ip_on_launch == false])
    error_message = "subnets públicas não podem atribuir IP público automaticamente"
  }
  assert {
    condition     = length(aws_route_table.data.route) == 0
    error_message = "subnets de dados não podem ter rota para fora da VPC"
  }
}

run "prod_tem_um_nat_por_az" {
  command = plan
  assert {
    condition     = length(aws_nat_gateway.this) == 3
    error_message = "prod (default) precisa de 1 NAT por AZ"
  }
}

run "staging_com_nat_unico" {
  command   = plan
  variables { single_nat_gateway = true }
  assert {
    condition     = length(aws_nat_gateway.this) == 1
    error_message = "single_nat_gateway deve criar 1 NAT"
  }
}

run "rejeita_duas_azs" {
  command         = plan
  variables { azs = ["us-east-1a", "us-east-1b"] }
  expect_failures = [var.azs]
}
