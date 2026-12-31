locals {
  github_oidc_domain = join(".", ["token", "actions", "githubusercontent", "com"])
  aws_sts_audience   = join(".", ["sts", "amazonaws", "com"])
}

resource "aws_iam_openid_connect_provider" "github" {
  url             = "https://${local.github_oidc_domain}"
  client_id_list  = [local.aws_sts_audience]
  thumbprint_list = ["6938fd4d98bab03faadb97b34396831e3780aea1", "1c58a3a8518e8759bf075b76b750d4f2df264fcd"]
}

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

resource "aws_iam_policy" "github_deploy_least_privilege" {
  name        = "${var.project_name}-github-deploy-policy"
  description = "Least-privilege deployment policy for Safari Chain Tracker CI/CD"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "TerraformRemoteStateAccess"
        Effect = "Allow"
        Action = [
          "s3:GetObject",
          "s3:PutObject",
          "s3:DeleteObject",
          "s3:ListBucket"
        ]
        Resource = [
          aws_s3_bucket.tf_state.arn,
          "${aws_s3_bucket.tf_state.arn}/*"
        ]
      },
      {
        Sid    = "TerraformStateLocking"
        Effect = "Allow"
        Action = [
          "dynamodb:GetItem",
          "dynamodb:PutItem",
          "dynamodb:DeleteItem",
          "dynamodb:DescribeTable"
        ]
        Resource = aws_dynamodb_table.tf_locks.arn
      },
      {
        Sid    = "KMSManagementForProject"
        Effect = "Allow"
        Action = [
          "kms:*"
        ]
        Resource = "*"
      },
      {
        Sid    = "ServerlessWorkloadProvisioning"
        Effect = "Allow"
        Action = [
          "apigateway:*",
          "lambda:*",
          "dynamodb:*",
          "sns:*",
          "sqs:*",
          "logs:*",
          "cloudwatch:*",
          "wafv2:*",
          "xray:*"
        ]
        Resource = "*"
      },
      {
        Sid    = "ScopedIAMForWorkloadRoles"
        Effect = "Allow"
        Action = [
          "iam:GetRole",
          "iam:CreateRole",
          "iam:DeleteRole",
          "iam:UpdateAssumeRolePolicy",
          "iam:TagRole",
          "iam:UntagRole",
          "iam:ListRolePolicies",
          "iam:ListAttachedRolePolicies",
          "iam:ListInstanceProfilesForRole",
          "iam:GetRolePolicy",
          "iam:PutRolePolicy",
          "iam:DeleteRolePolicy",
          "iam:PassRole",
          "iam:CreateServiceLinkedRole"
        ]
        Resource = [
          "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/${var.project_name}-*",
          "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/aws-service-role/*"
        ]
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "least_privilege_deploy" {
  role       = aws_iam_role.github_actions_deploy.name
  policy_arn = aws_iam_policy.github_deploy_least_privilege.arn
}

resource "aws_iam_role" "github_actions_deploy" {
  name = "${var.project_name}-github-oidc-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Federated = aws_iam_openid_connect_provider.github.arn
        }
        Action = "sts:AssumeRoleWithWebIdentity"
        Condition = {
          StringEquals = {
            "${local.github_oidc_domain}:aud" = local.aws_sts_audience
          }
          StringLike = {
            "${local.github_oidc_domain}:sub" = "repo:Ashan-Dissanayake*/Safari-Chain-Tracker*:ref:refs/heads/main"
          }
        }
      }
    ]
  })

  lifecycle {
    ignore_changes = [assume_role_policy]
  }
}

resource "aws_iam_role" "github_actions_pr_plan" {
  name = "${var.project_name}-github-oidc-pr-plan-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Federated = aws_iam_openid_connect_provider.github.arn
        }
        Action = "sts:AssumeRoleWithWebIdentity"
        Condition = {
          StringEquals = {
            "${local.github_oidc_domain}:aud" = local.aws_sts_audience
          }
          StringLike = {
            "${local.github_oidc_domain}:sub" = "repo:Ashan-Dissanayake*/Safari-Chain-Tracker*:pull_request"
          }
        }
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "pr_plan_readonly" {
  role       = aws_iam_role.github_actions_pr_plan.name
  policy_arn = "arn:aws:iam::aws:policy/ReadOnlyAccess"
}

resource "aws_iam_role_policy" "pr_plan_state_lock" {
  name = "${var.project_name}-pr-plan-state-lock"
  role = aws_iam_role.github_actions_pr_plan.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["dynamodb:GetItem", "dynamodb:PutItem", "dynamodb:DeleteItem"]
        Resource = aws_dynamodb_table.tf_locks.arn
      },
      {
        Effect   = "Allow"
        Action   = ["kms:Decrypt", "kms:Encrypt", "kms:GenerateDataKey*", "kms:DescribeKey"]
        Resource = aws_kms_key.tfstate_kms.arn
      }
    ]
  })
}

