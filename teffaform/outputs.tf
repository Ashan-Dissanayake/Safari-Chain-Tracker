output "api_endpoint_url" {
  description = "Invoke URL for Telemetry API"
  value       = "${aws_api_gateway_stage.prod_stage.invoke_url}/telemetry"
}

output "device_api_key" {
  description = "API Key for authenticating Edge Simulator"
  value       = aws_api_gateway_api_key.jeep_api_key.value
  sensitive   = true
}
