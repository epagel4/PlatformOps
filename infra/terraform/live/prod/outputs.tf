output "cluster_name" { value = module.eks.cluster_name }
output "data_subnets_cidr" { value = module.network.data_subnets_cidr }
output "rds_endpoints" { value = { for k, m in module.rds : k => m.endpoint } }
output "cache_endpoints" { value = { for k, m in module.cache : k => m.primary_endpoint } }
output "msk_bootstrap" { value = module.msk.bootstrap_brokers_iam }
output "irsa_roles" { value = module.iam.role_arns }
