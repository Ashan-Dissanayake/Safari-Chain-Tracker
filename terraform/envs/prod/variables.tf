variable "aws_region" {
  description = "AWS region to deploy prod resources"
  type        = string
  default     = "ap-south-1"
}

variable "project_name" {
  description = "Project prefix for resource naming"
  type        = string
  default     = "safari-safety-tracker"
}

variable "admin_email" {
  description = "Email address to receive speed/geofence alerts"
  type        = string
}
