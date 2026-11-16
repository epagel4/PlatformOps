output "vpc_id" { value = aws_vpc.this.id }
output "vpc_cidr" { value = aws_vpc.this.cidr_block }
output "public_subnet_ids" { value = aws_subnet.public[*].id }
output "private_subnet_ids" { value = aws_subnet.private[*].id }
output "data_subnet_ids" { value = aws_subnet.data[*].id }
output "data_subnets_cidr" {
  description = "Agregado das subnets de dados: é o ipBlock das NetworkPolicies de egress em staging/prod."
  value       = cidrsubnet(var.cidr, 3, 1)
}
