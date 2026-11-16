variable "name" { type = string }
variable "env" {
  type = string
  validation {
    condition     = contains(["staging", "prod"], var.env)
    error_message = "env: staging ou prod."
  }
}
variable "oidc_provider_arn" { type = string }
variable "oidc_issuer" {
  description = "Issuer do OIDC do EKS sem https:// (oidc.eks.<região>.amazonaws.com/id/...)."
  type        = string
}
variable "msk_cluster_arn" { type = string }
variable "attachments_bucket_arn" {
  description = "Bucket S3 de anexos do TenantHub (substitui o SeaweedFS)."
  type        = string
}
variable "tags" {
  type    = map(string)
  default = {}
}
