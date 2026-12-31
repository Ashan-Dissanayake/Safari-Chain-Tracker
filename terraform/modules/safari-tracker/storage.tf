resource "aws_dynamodb_table" "telemetry_table" {
  name         = "${local.name_prefix}-telemetry"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "vehicle_id"
  range_key    = "timestamp"

  attribute {
    name = "vehicle_id"
    type = "S"
  }

  attribute {
    name = "timestamp"
    type = "N"
  }

  ttl {
    attribute_name = "expires_at"
    enabled        = true
  }

  point_in_time_recovery {
    enabled = true
  }

  server_side_encryption {
    enabled     = true
    kms_key_arn = aws_kms_key.tracker_kms.arn
  }
}

resource "aws_dynamodb_table" "alert_cooldown" {
  name         = "${local.name_prefix}-alert-cooldown"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "vehicle_id"

  attribute {
    name = "vehicle_id"
    type = "S"
  }

  ttl {
    attribute_name = "expires_at"
    enabled        = true
  }

  point_in_time_recovery {
    enabled = true
  }

  server_side_encryption {
    enabled     = true
    kms_key_arn = aws_kms_key.tracker_kms.arn
  }
}

resource "aws_sqs_queue" "lambda_dlq" {
  name              = "${local.name_prefix}-dlq"
  kms_master_key_id = aws_kms_key.tracker_kms.id
}
