resource "aws_kms_key" "tracker_kms" {
  description             = "KMS key for Safari Tracker encryption"
  deletion_window_in_days = 7
  enable_key_rotation     = true
}

resource "aws_kms_alias" "tracker_kms_alias" {
  name          = "alias/${var.project_name}-key"
  target_key_id = aws_kms_key.tracker_kms.key_id
}
