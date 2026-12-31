terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project   = var.project_name
      Layer     = "bootstrap"
      ManagedBy = "Terraform"
    }
  }
}

# Dedicated CMK for Terraform remote state bucket (decoupled from workload environments)
resource "aws_kms_key" "tfstate_kms" {
  description             = "KMS CMK for Safari Tracker Terraform remote state"
  deletion_window_in_days = 7
  enable_key_rotation     = true

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "EnableRootAccountFullAccess"
        Effect = "Allow"
        Principal = {
          AWS = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"
        }
        Action   = "kms:*"
        Resource = "*"
      }
    ]
  })
}

resource "aws_kms_alias" "tfstate_kms_alias" {
  name          = "alias/${var.project_name}-tfstate-key"
  target_key_id = aws_kms_key.tfstate_kms.key_id
}
