locals {
  github_oidc_domain = join(".", ["token", "actions", "githubusercontent", "com"])
  aws_sts_audience   = join(".", ["sts", "amazonaws", "com"])
}

# 1. Register GitHub as an OIDC Identity Provider
resource "aws_iam_openid_connect_provider" "github" {
  url             = "https://${local.github_oidc_domain}"
  client_id_list  = [local.aws_sts_audience]
  thumbprint_list = ["6938fd4d98bab03faadb97b34396831e3780aea1"]
}

# 2. IAM Role for GitHub Actions OIDC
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
}

# 3. Attach Deployment Permissions
resource "aws_iam_role_policy_attachment" "deploy_permissions" {
  role       = aws_iam_role.github_actions_deploy.name
  policy_arn = "arn:aws:iam::aws:policy/PowerUserAccess"
}

resource "aws_iam_role_policy_attachment" "iam_permissions" {
  role       = aws_iam_role.github_actions_deploy.name
  policy_arn = "arn:aws:iam::aws:policy/IAMFullAccess"
}
