# 1. Dead-Letter Queue Depth Alarm (Zero silent telemetry drops)
resource "aws_cloudwatch_metric_alarm" "dlq_messages_alarm" {
  alarm_name          = "${local.name_prefix}-dlq-depth-alarm"
  alarm_description   = "Triggers when one or more failed telemetry events land in the SQS DLQ."
  comparison_operator = "GreaterThanOrEqualToThreshold"
  evaluation_periods  = 1
  metric_name         = "ApproximateNumberOfMessagesVisible"
  namespace           = "AWS/SQS"
  period              = 60
  statistic           = "Sum"
  threshold           = 1
  treat_missing_data  = "notBreaching"

  dimensions = {
    QueueName = aws_sqs_queue.lambda_dlq.name
  }

  alarm_actions = [aws_sns_topic.alert_topic.arn]
  ok_actions    = [aws_sns_topic.alert_topic.arn]
}

# 2. Lambda Execution Errors Alarm
resource "aws_cloudwatch_metric_alarm" "lambda_errors_alarm" {
  alarm_name          = "${local.name_prefix}-lambda-errors-alarm"
  alarm_description   = "Triggers when the rule-engine Lambda throws execution errors."
  comparison_operator = "GreaterThanOrEqualToThreshold"
  evaluation_periods  = 1
  metric_name         = "Errors"
  namespace           = "AWS/Lambda"
  period              = 60
  statistic           = "Sum"
  threshold           = 1
  treat_missing_data  = "notBreaching"

  dimensions = {
    FunctionName = aws_lambda_function.rule_engine.function_name
  }

  alarm_actions = [aws_sns_topic.alert_topic.arn]
}

# 3. API Gateway 5XX Server Error Alarm
resource "aws_cloudwatch_metric_alarm" "apigw_5xx_alarm" {
  alarm_name          = "${local.name_prefix}-apigw-5xx-alarm"
  alarm_description   = "Triggers when API Gateway returns 5XX integration/backend errors."
  comparison_operator = "GreaterThanOrEqualToThreshold"
  evaluation_periods  = 1
  metric_name         = "5XXError"
  namespace           = "AWS/ApiGateway"
  period              = 60
  statistic           = "Sum"
  threshold           = 1
  treat_missing_data  = "notBreaching"

  dimensions = {
    ApiName = aws_api_gateway_rest_api.tracker_api.name
    Stage   = aws_api_gateway_stage.env_stage.stage_name
  }

  alarm_actions = [aws_sns_topic.alert_topic.arn]
}

# 4. API Gateway 4XX Abuse / Spoofing Spike Alarm
resource "aws_cloudwatch_metric_alarm" "apigw_4xx_spike_alarm" {
  alarm_name          = "${local.name_prefix}-apigw-4xx-spike-alarm"
  alarm_description   = "Detects abnormal 4XX spikes (invalid API keys, malformed payloads, or brute-force attempts)."
  comparison_operator = "GreaterThanOrEqualToThreshold"
  evaluation_periods  = 1
  metric_name         = "4XXError"
  namespace           = "AWS/ApiGateway"
  period              = 300
  statistic           = "Sum"
  threshold           = 20
  treat_missing_data  = "notBreaching"

  dimensions = {
    ApiName = aws_api_gateway_rest_api.tracker_api.name
    Stage   = aws_api_gateway_stage.env_stage.stage_name
  }

  alarm_actions = [aws_sns_topic.alert_topic.arn]
}

# 5. Operational CloudWatch Dashboard
resource "aws_cloudwatch_dashboard" "tracker_dashboard" {
  dashboard_name = "${local.name_prefix}-observability"

  dashboard_body = jsonencode({
    widgets = [
      {
        type   = "metric"
        x      = 0
        y      = 0
        width  = 12
        height = 6
        properties = {
          title  = "API Gateway Requests & Errors"
          region = data.aws_region.current.name
          stat   = "Sum"
          period = 60
          metrics = [
            ["AWS/ApiGateway", "Count", "ApiName", aws_api_gateway_rest_api.tracker_api.name, "Stage", aws_api_gateway_stage.env_stage.stage_name],
            [".", "4XXError", ".", ".", ".", "."],
            [".", "5XXError", ".", ".", ".", "."]
          ]
        }
      },
      {
        type   = "metric"
        x      = 12
        y      = 0
        width  = 12
        height = 6
        properties = {
          title  = "Lambda Invocations, Errors & DLQ Depth"
          region = data.aws_region.current.name
          stat   = "Sum"
          period = 60
          metrics = [
            ["AWS/Lambda", "Invocations", "FunctionName", aws_lambda_function.rule_engine.function_name],
            [".", "Errors", ".", "."],
            ["AWS/SQS", "ApproximateNumberOfMessagesVisible", "QueueName", aws_sqs_queue.lambda_dlq.name]
          ]
        }
      }
    ]
  })
}
