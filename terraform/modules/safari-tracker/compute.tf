resource "aws_sns_topic" "alert_topic" {
  name              = "${local.name_prefix}-alerts"
  kms_master_key_id = aws_kms_key.tracker_kms.id
}

resource "aws_sns_topic_subscription" "admin_email_sub" {
  topic_arn = aws_sns_topic.alert_topic.arn
  protocol  = "email"
  endpoint  = var.admin_email
}

resource "aws_cloudwatch_log_group" "lambda_logs" {
  name              = "/aws/lambda/${local.name_prefix}-rule-engine"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.tracker_kms.arn
}

resource "aws_lambda_function" "rule_engine" {
  filename         = data.archive_file.lambda_zip.output_path
  function_name    = "${local.name_prefix}-rule-engine"
  role             = aws_iam_role.lambda_exec_role.arn
  handler          = "lambda_function.lambda_handler"
  source_code_hash = data.archive_file.lambda_zip.output_base64sha256
  runtime          = "python3.11"
  memory_size      = 128
  timeout          = 10
  kms_key_arn      = aws_kms_key.tracker_kms.arn

  tracing_config {
    mode = "Active"
  }

  dead_letter_config {
    target_arn = aws_sqs_queue.lambda_dlq.arn
  }

  environment {
    variables = {
      TABLE_NAME             = aws_dynamodb_table.telemetry_table.name
      COOLDOWN_TABLE_NAME    = aws_dynamodb_table.alert_cooldown.name
      TOPIC_ARN              = aws_sns_topic.alert_topic.arn
      DLQ_URL                = aws_sqs_queue.lambda_dlq.url
      SPEED_LIMIT_KMH        = tostring(var.speed_limit_kmh)
      ALERT_COOLDOWN_SECONDS = tostring(var.alert_cooldown_seconds)
    }
  }

  depends_on = [aws_cloudwatch_log_group.lambda_logs]
}

