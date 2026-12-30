output "api_endpoint_url" {
  description = "Invoke URL for Prod Telemetry API"
  value       = module.safari_tracker.api_endpoint_url
}

output "device_api_key" {
  description = "API Key for authenticating Prod Edge Simulator"
  value       = module.safari_tracker.device_api_key
  sensitive   = true
}
