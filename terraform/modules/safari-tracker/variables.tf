variable "project_name" {
  description = "Project prefix for resource naming"
  type        = string
}

variable "environment" {
  description = "Deployment environment (e.g., dev, prod)"
  type        = string
}

variable "admin_email" {
  description = "Email address to receive speed/geofence alerts"
  type        = string
}

variable "lambda_source_path" {
  description = "Path to Lambda Python source file"
  type        = string
}

variable "api_rate_limit" {
  description = "API Gateway steady-state requests per second limit"
  type        = number
  default     = 10
}

variable "api_burst_limit" {
  description = "API Gateway burst request limit"
  type        = number
  default     = 20
}

variable "speed_limit_kmh" {
  description = "Speed threshold in km/h before triggering safety alerts"
  type        = number
  default     = 40.0
}

variable "alert_cooldown_seconds" {
  description = "Minimum seconds between consecutive speed alerts per vehicle"
  type        = number
  default     = 300
}

variable "enable_waf" {
  description = "Attach Regional AWS WAFv2 Web ACL to API Gateway stage"
  type        = bool
  default     = true
}

variable "waf_rate_limit" {
  description = "Max requests per 5-minute window per IP allowed by WAF"
  type        = number
  default     = 300
}

variable "manage_apigw_account" {
  description = "Manage the regional API Gateway CloudWatch Logs account role singleton"
  type        = bool
  default     = true
}
