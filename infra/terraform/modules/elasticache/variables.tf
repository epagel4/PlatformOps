variable "name" { type = string }
variable "vpc_id" { type = string }
variable "data_subnet_ids" { type = list(string) }
variable "client_security_group_ids" { type = list(string) }
variable "node_type" {
  type    = string
  default = "cache.m7g.large"
}
variable "replicas" {
  description = "Réplicas por shard (failover automático exige >= 1)."
  type        = number
  default     = 1
  validation {
    condition     = var.replicas >= 1
    error_message = "Pelo menos 1 réplica: failover automático e Multi-AZ."
  }
}
variable "tags" {
  type    = map(string)
  default = {}
}
