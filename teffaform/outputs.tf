output "api_endpoint_url" {
  description = "Invoke URL for Telemetry API"
  value       = "${aws_api_gateway_stage.prod_stage.invoke_url}/telemetry"
}

output "device_api_key" {
  description = "API Key for authenticating Edge Simulator"
  value       = aws_api_gateway_api_key.jeep_api_key.value
  sensitive   = true
}

output "github_oidc_role_arn" {
  description = "ARN of the IAM Role for GitHub Actions OIDC"
  value       = aws_iam_role.github_actions_deploy.arn
}