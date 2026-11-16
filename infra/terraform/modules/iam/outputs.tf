output "role_arns" {
  description = "namespace/serviceaccount → ARN da role (vai na anotação eks.amazonaws.com/role-arn via values de prod)."
  value       = { for k, r in aws_iam_role.sa : k => r.arn }
}
