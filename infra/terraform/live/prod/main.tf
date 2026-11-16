# prod: composição dos módulos. Os endpoints de saída alimentam environments/prod/*/values.yaml.
locals {
  name     = "platformops-prod"
  projects = ["instapay", "tenanthub", "fraudguard"]
}

module "network" {
  source             = "../../modules/network"
  name               = local.name
  azs                = ["us-east-1a", "us-east-1b", "us-east-1c"]
  single_nat_gateway = false
}

module "eks" {
  source              = "../../modules/eks"
  name                = local.name
  private_subnet_ids  = module.network.private_subnet_ids
  node_instance_types = ["m7g.large"]
  node_min            = 3
  public_access_cidrs = var.api_allowed_cidrs
  admin_role_arns     = var.admin_role_arns
}

module "rds" {
  for_each                  = toset(local.projects)
  source                    = "../../modules/rds"
  name                      = "${local.name}-${each.key}"
  vpc_id                    = module.network.vpc_id
  data_subnet_ids           = module.network.data_subnet_ids
  client_security_group_ids = [module.eks.cluster_security_group_id]
  instance_class            = "db.m7g.large"
  multi_az                  = true
  deletion_protection       = true
}

module "cache" {
  for_each                  = toset(local.projects)
  source                    = "../../modules/elasticache"
  name                      = "${local.name}-${each.key}"
  vpc_id                    = module.network.vpc_id
  data_subnet_ids           = module.network.data_subnet_ids
  client_security_group_ids = [module.eks.cluster_security_group_id]
  node_type                 = "cache.m7g.large"
}

module "msk" {
  source                    = "../../modules/msk"
  name                      = local.name
  vpc_id                    = module.network.vpc_id
  data_subnet_ids           = module.network.data_subnet_ids
  client_security_group_ids = [module.eks.cluster_security_group_id]
  broker_instance_type      = "kafka.m7g.large"
  broker_volume_gb          = 200
}

resource "aws_s3_bucket" "attachments" {
  bucket = "${local.name}-tenanthub-attachments"
}

resource "aws_s3_bucket_public_access_block" "attachments" {
  bucket                  = aws_s3_bucket.attachments.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "attachments" {
  bucket = aws_s3_bucket.attachments.id
  rule {
    apply_server_side_encryption_by_default { sse_algorithm = "aws:kms" }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_versioning" "attachments" {
  bucket = aws_s3_bucket.attachments.id
  versioning_configuration { status = "Enabled" }
}

resource "aws_s3_bucket_lifecycle_configuration" "attachments" {
  bucket = aws_s3_bucket.attachments.id
  rule {
    id     = "versoes-antigas-e-uploads-incompletos"
    status = "Enabled"
    filter {}
    noncurrent_version_expiration { noncurrent_days = 30 }
    abort_incomplete_multipart_upload { days_after_initiation = 1 }
  }
}

module "iam" {
  source                 = "../../modules/iam"
  name                   = local.name
  env                    = "prod"
  oidc_provider_arn      = module.eks.oidc_provider_arn
  oidc_issuer            = module.eks.oidc_issuer
  msk_cluster_arn        = module.msk.cluster_arn
  attachments_bucket_arn = aws_s3_bucket.attachments.arn
}
