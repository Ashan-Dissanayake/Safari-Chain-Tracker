# 1. REST API Gateway
resource "aws_api_gateway_rest_api" "tracker_api" {
  name = "${local.name_prefix}-api"
}

resource "aws_api_gateway_resource" "telemetry_resource" {
  rest_api_id = aws_api_gateway_rest_api.tracker_api.id
  parent_id   = aws_api_gateway_rest_api.tracker_api.root_resource_id
  path_part   = "telemetry"
}

# JSON Schema Model for edge request validation
resource "aws_api_gateway_model" "telemetry_model" {
  rest_api_id  = aws_api_gateway_rest_api.tracker_api.id
  name         = "TelemetryPayload"
  description  = "Schema validating safari jeep telemetry payloads"
  content_type = "application/json"

  schema = jsonencode({
    "$schema"            = "http://json-schema.org/draft-04/schema#"
    title                = "TelemetryPayload"
    type                 = "object"
    required             = ["vehicle_id", "speed", "latitude", "longitude"]
    additionalProperties = false
    properties = {
      vehicle_id = {
        type      = "string"
        minLength = 1
        maxLength = 64
      }
      speed = {
        type    = "number"
        minimum = 0
        maximum = 200
      }
      latitude = {
        type    = "number"
        minimum = -90
        maximum = 90
      }
      longitude = {
        type    = "number"
        minimum = -180
        maximum = 180
      }
    }
  })
}

resource "aws_api_gateway_request_validator" "telemetry_validator" {
  name                        = "${local.name_prefix}-body-validator"
  rest_api_id                 = aws_api_gateway_rest_api.tracker_api.id
  validate_request_body       = true
  validate_request_parameters = false
}

# Require API Key + JSON Schema Validation on POST requests
resource "aws_api_gateway_method" "post_telemetry" {
  rest_api_id          = aws_api_gateway_rest_api.tracker_api.id
  resource_id          = aws_api_gateway_resource.telemetry_resource.id
  http_method          = "POST"
  authorization        = "NONE"
  api_key_required     = true
  request_validator_id = aws_api_gateway_request_validator.telemetry_validator.id
  request_models = {
    "application/json" = aws_api_gateway_model.telemetry_model.name
  }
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
      aws_api_gateway_model.telemetry_model.schema,
      aws_api_gateway_request_validator.telemetry_validator.id,
      aws_api_gateway_method.post_telemetry.id,
      aws_api_gateway_method.post_telemetry.request_validator_id,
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

# Allow API Gateway to invoke Lambda (strictly scoped to stage + POST /telemetry)
resource "aws_lambda_permission" "apigw_lambda" {
  statement_id  = "AllowExecutionFromAPIGateway"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.rule_engine.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_api_gateway_rest_api.tracker_api.execution_arn}/${aws_api_gateway_stage.env_stage.stage_name}/POST/telemetry"
}
