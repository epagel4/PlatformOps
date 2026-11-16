variable "api_allowed_cidrs" {
  description = "CIDRs (VPN/escritório) que alcançam a API do EKS. Vazio = só endpoint privado."
  type        = list(string)
  default     = []
}
variable "admin_role_arns" {
  description = "Roles do SSO com cluster-admin."
  type        = list(string)
  default     = []
}
