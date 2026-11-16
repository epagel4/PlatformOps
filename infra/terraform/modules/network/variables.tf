variable "name" {
  description = "Prefixo dos recursos (ex.: platformops-prod)."
  type        = string
}

variable "cidr" {
  description = "CIDR da VPC. /16 dividido em público, privado (nós/pods) e dados (RDS, ElastiCache, MSK)."
  type        = string
  default     = "10.40.0.0/16"
  validation {
    condition     = can(cidrnetmask(var.cidr)) && endswith(var.cidr, "/16")
    error_message = "Use um /16: o plano de subnets abaixo assume esse tamanho."
  }
}

variable "azs" {
  description = "Exatamente 3 AZs: RDS Multi-AZ, MSK e o spread dos nós dependem disso."
  type        = list(string)
  validation {
    condition     = length(var.azs) == 3
    error_message = "São necessárias exatamente 3 AZs."
  }
}

variable "single_nat_gateway" {
  description = "true = 1 NAT (staging, mais barato); false = 1 NAT por AZ (prod, sem ponto único de falha)."
  type        = bool
  default     = false
}

variable "flow_logs_retention_days" {
  type    = number
  default = 365
}

variable "tags" {
  type    = map(string)
  default = {}
}
