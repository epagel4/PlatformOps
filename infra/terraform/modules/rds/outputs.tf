output "endpoint" { value = aws_db_instance.this.address }
output "master_secret_arn" {
  description = "Secret do Secrets Manager com a senha master (rotacionada pelo RDS); o ESO lê daqui."
  value       = aws_db_instance.this.master_user_secret[0].secret_arn
}
output "security_group_id" { value = aws_security_group.this.id }
