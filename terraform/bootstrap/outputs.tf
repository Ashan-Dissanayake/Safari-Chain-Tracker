output "tf_state_bucket" {
  description = "S3 bucket name for Terraform remote state"
  value       = aws_s3_bucket.tf_state.bucket
}

output "tf_locks_table" {
  description = "DynamoDB table name for Terraform state locking"
  value       = aws_dynamodb_table.tf_locks.name
}

output "tfstate_kms_key_arn" {
  description = "KMS CMK ARN encrypting the Terraform remote state bucket"
  value       = aws_kms_key.tfstate_kms.arn
}

output "github_oidc_role_arn" {
  description = "ARN of the IAM Role for GitHub Actions OIDC"
  value       = aws_iam_role.github_actions_deploy.arn
}

output "github_oidc_pr_plan_role_arn" {
  description = "ARN of the Read-Only IAM Role for GitHub Actions PR Plan"
  value       = aws_iam_role.github_actions_pr_plan.arn
}
