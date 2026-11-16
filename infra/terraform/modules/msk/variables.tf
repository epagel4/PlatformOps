variable "name" { type = string }
variable "vpc_id" { type = string }
variable "data_subnet_ids" { type = list(string) }
variable "client_security_group_ids" { type = list(string) }
variable "kafka_version" {
  type    = string
  default = "3.9.x"
}
variable "broker_instance_type" {
  type    = string
  default = "kafka.m7g.large"
}
variable "broker_volume_gb" {
  type    = number
  default = 100
}
variable "log_retention_days" {
  type    = number
  default = 365
}
variable "tags" {
  type    = map(string)
  default = {}
}
