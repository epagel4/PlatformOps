variable "name" { type = string }
variable "kubernetes_version" {
  type    = string
  default = "1.35"
}
variable "vpc_id" { type = string }
variable "private_subnet_ids" {
  type = list(string)
  validation {
    condition     = length(var.private_subnet_ids) == 3
    error_message = "Nós em 3 AZs (uma subnet privada por AZ)."
  }
}
variable "public_access_cidrs" {
  description = "Quem alcança o endpoint público da API. Vazio = endpoint só privado (via VPN/bastion)."
  type        = list(string)
  default     = []
  validation {
    condition     = !contains(var.public_access_cidrs, "0.0.0.0/0")
    error_message = "Endpoint da API aberto para a internet inteira não é permitido."
  }
}
variable "node_instance_types" {
  description = "Graviton (arm64): as imagens Jib são multi-arch e ~20% mais baratas por vCPU."
  type        = list(string)
  default     = ["m7g.large"]
}
variable "node_min" {
  type    = number
  default = 3
}
variable "node_max" {
  type    = number
  default = 9
}
variable "node_desired" {
  type    = number
  default = 3
}
variable "admin_role_arns" {
  description = "Roles IAM com acesso cluster-admin (access entries; sem aws-auth ConfigMap)."
  type        = list(string)
  default     = []
}
variable "log_retention_days" {
  type    = number
  default = 90
}
variable "tags" {
  type    = map(string)
  default = {}
}
