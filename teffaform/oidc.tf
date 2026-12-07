# 1. Register GitHub as an OIDC Identity Provider
resource "aws_iam_openid_connect_provider" "github" {
  url             = "https://githubusercontent.com"
  client_id_list  = ["https://amazonaws.com"]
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
            "https://githubusercontent.com:aud" = "https://amazonaws.com"
          }
          StringLike = {
            "https://githubusercontent.com:sub" = "repo:YOUR_GITHUB_USERNAME/safari-chain-tracker:ref:refs/heads/main"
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

# Allow IAM role management for Terraform updates
resource "aws_iam_role_policy_attachment" "iam_permissions" {
  role       = aws_iam_role.github_actions_deploy.name
  policy_arn = "arn:aws:iam::aws:policy/IAMFullAccess"
}
