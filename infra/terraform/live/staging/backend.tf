terraform {
  required_version = ">= 1.10"
  backend "s3" {
    bucket       = "platformops-tfstate"
    key          = "staging/terraform.tfstate"
    region       = "us-east-1"
    encrypt      = true
    use_lockfile = true # lock nativo do S3 (sem DynamoDB)
  }
  required_providers {
    aws    = { source = "hashicorp/aws", version = "~> 6.73" }
    tls    = { source = "hashicorp/tls", version = "~> 4.1" }
    random = { source = "hashicorp/random", version = "~> 3.7" }
  }
}

provider "aws" {
  region = "us-east-1"
  default_tags { tags = { project = "platformops", env = "staging", managed-by = "terraform" } }
}
