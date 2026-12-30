variable "aws_region" {
  description = "AWS region to deploy bootstrap resources"
  type        = string
  default     = "ap-south-1"
}

variable "project_name" {
  description = "Project prefix for resource naming"
  type        = string
  default     = "safari-safety-tracker"
}

variable "state_bucket_name" {
  description = "Globally unique S3 bucket name for Terraform remote state"
  type        = string
  default     = "safari-tfstate-eco-friendly-safari"
}
