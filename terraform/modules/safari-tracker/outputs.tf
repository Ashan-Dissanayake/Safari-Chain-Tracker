output "api_endpoint_url" {
  description = "Invoke URL for Telemetry API"
  value       = "${aws_api_gateway_stage.env_stage.invoke_url}/telemetry"
}

output "device_api_key" {
  description = "API Key for authenticating Edge Simulator"
  value       = aws_api_gateway_api_key.jeep_api_key.value
  sensitive   = true
}

output "kms_key_arn" {
  description = "ARN of the workload KMS CMK"
  value       = aws_kms_key.tracker_kms.arn
}

output "dynamodb_table_name" {
  description = "Name of the telemetry DynamoDB table"
  value       = aws_dynamodb_table.telemetry_table.name
}

output "lambda_function_name" {
  description = "Name of the Lambda rule engine function"
  value       = aws_lambda_function.rule_engine.function_name
}

output "sns_topic_arn" {
  description = "ARN of the SNS alert topic"
  value       = aws_sns_topic.alert_topic.arn
}

output "dlq_arn" {
  description = "ARN of the SQS Dead-Letter Queue"
  value       = aws_sqs_queue.lambda_dlq.arn
}

output "cooldown_table_name" {
  description = "Name of the alert cooldown DynamoDB table"
  value       = aws_dynamodb_table.alert_cooldown.name
}
