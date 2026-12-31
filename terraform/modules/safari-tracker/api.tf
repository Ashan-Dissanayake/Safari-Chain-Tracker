# 1. REST API Gateway
resource "aws_api_gateway_rest_api" "tracker_api" {
  name = "${local.name_prefix}-api"
}

resource "aws_api_gateway_resource" "telemetry_resource" {
  rest_api_id = aws_api_gateway_rest_api.tracker_api.id
  parent_id   = aws_api_gateway_rest_api.tracker_api.root_resource_id
  path_part   = "telemetry"
}

# Require API Key on POST requests (Spoofing protection)
resource "aws_api_gateway_method" "post_telemetry" {
  rest_api_id      = aws_api_gateway_rest_api.tracker_api.id
  resource_id      = aws_api_gateway_resource.telemetry_resource.id
  http_method      = "POST"
  authorization    = "NONE"
  api_key_required = true
}

resource "aws_api_gateway_integration" "lambda_integration" {
  rest_api_id             = aws_api_gateway_rest_api.tracker_api.id
  resource_id             = aws_api_gateway_resource.telemetry_resource.id
  http_method             = aws_api_gateway_method.post_telemetry.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.rule_engine.invoke_arn
}

resource "aws_api_gateway_deployment" "api_deployment" {
  rest_api_id = aws_api_gateway_rest_api.tracker_api.id

  triggers = {
    redeployment = sha1(jsonencode([
      aws_api_gateway_resource.telemetry_resource.id,
      aws_api_gateway_method.post_telemetry.id,
      aws_api_gateway_integration.lambda_integration.id,
    ]))
  }

  lifecycle {
    create_before_destroy = true
  }

  depends_on = [aws_api_gateway_integration.lambda_integration]
}

resource "aws_api_gateway_stage" "env_stage" {
  deployment_id        = aws_api_gateway_deployment.api_deployment.id
  rest_api_id          = aws_api_gateway_rest_api.tracker_api.id
  stage_name           = var.environment
  xray_tracing_enabled = true
}

# 2. DoS Protection: Rate Limiting & Throttling
resource "aws_api_gateway_usage_plan" "tracker_usage_plan" {
  name = "${local.name_prefix}-usage-plan"

  api_stages {
    api_id = aws_api_gateway_rest_api.tracker_api.id
    stage  = aws_api_gateway_stage.env_stage.stage_name
  }

  throttle_settings {
    burst_limit = var.api_burst_limit
    rate_limit  = var.api_rate_limit
  }
}

# 3. API Key for Edge Simulator
resource "aws_api_gateway_api_key" "jeep_api_key" {
  name = "${local.name_prefix}-jeep-device-key"
}

resource "aws_api_gateway_usage_plan_key" "main" {
  key_id        = aws_api_gateway_api_key.jeep_api_key.id
  key_type      = "API_KEY"
  usage_plan_id = aws_api_gateway_usage_plan.tracker_usage_plan.id
}

# Allow API Gateway to invoke Lambda
resource "aws_lambda_permission" "apigw_lambda" {
  statement_id  = "AllowExecutionFromAPIGateway"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.rule_engine.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_api_gateway_rest_api.tracker_api.execution_arn}/*/*"
}
