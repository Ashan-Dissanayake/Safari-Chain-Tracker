terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    archive = {
      source  = "hashicorp/archive"
      version = "~> 2.0"
    }
  }

  backend "s3" {
    bucket         = "safari-tfstate-eco-friendly-safari"
    key            = "safari-safety-tracker/prod/terraform.tfstate"
    region         = "ap-south-1"
    dynamodb_table = "safari-safety-tracker-tf-locks"
    encrypt        = true
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project     = var.project_name
      Environment = "prod"
      ManagedBy   = "Terraform"
    }
  }
}

module "safari_tracker" {
  source = "../../modules/safari-tracker"

  project_name         = var.project_name
  environment          = "prod"
  admin_email          = var.admin_email
  lambda_source_path   = "${path.module}/../../../src/lambda_function.py"
  api_rate_limit       = 10
  api_burst_limit      = 20
  enable_waf           = true
  manage_apigw_account = true
}
