# GitHub Actions の OIDC ID プロバイダーはアカウントに1つしか作れず、claude-log なども使う。
# resource-planner を消しても残るよう、管理を infra-global に移した (2026-12-01)。
# ここでは state から外すだけで、実物は消さない。
removed {
  from = aws_iam_openid_connect_provider.github

  lifecycle {
    destroy = false
  }
}

# data "aws_iam_openid_connect_provider" は iam:ListOpenIDConnectProviders を要する。
# GitHub Actions のロール (PowerUserAccess) には IAM の読み取り権限がないので、ARN を組み立てる
locals {
  github_oidc_provider_arn = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:oidc-provider/token.actions.githubusercontent.com"
}

resource "aws_iam_role" "github_actions" {
  name = "${var.project}-github-actions"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Federated = local.github_oidc_provider_arn
        }
        Action = "sts:AssumeRoleWithWebIdentity"
        Condition = {
          StringEquals = {
            "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
          }
          StringLike = {
            "token.actions.githubusercontent.com:sub" = "repo:tommykey-apps/resource-planner:*"
          }
        }
      }
    ]
  })
}

#
# #167: GitHub Actions OIDC role の権限を最小化。
#
# 旧: AdministratorAccess (root と同等) ← 漏洩時に AWS account 全権奪取の risk
# 新: PowerUserAccess (= AWS managed: iam:* / organizations:* / account:* を除く全 service)
#     + 自分自身の IAM resource を refresh するための read-only な iam: 権限のみ
#
# trade-off:
# - terraform apply で IAM resource (この role 自身 / OIDC provider) を **変更** する操作は
#   GitHub Actions 側からはできない。 IAM 系の change は admin creds で manual apply する運用。
# - 通常の deploy (Lambda update / ECR push / CloudFront invalidate / terraform apply の
#   IAM 以外の resource) は引き続き CI 経由で完結する。
#
# Refs:
# - AWS IAM Best Practices (least privilege):
#   https://docs.aws.amazon.com/IAM/latest/UserGuide/best-practices.html#grant-least-privilege
# - AWS Managed Policy "PowerUserAccess":
#   https://docs.aws.amazon.com/aws-managed-policy/latest/reference/PowerUserAccess.html
#
resource "aws_iam_role_policy_attachment" "github_actions_poweruser" {
  role       = aws_iam_role.github_actions.name
  policy_arn = "arn:aws:iam::aws:policy/PowerUserAccess"
}

# PowerUserAccess は iam:* を全 deny するため、 terraform が既存 IAM resource を
# refresh (state plan) するための **read-only な iam: 権限** をこの inline policy で補う。
# write 系 (Create/Update/Delete/Attach/Detach) は意図的に除外。
resource "aws_iam_role_policy" "github_actions_iam_readonly" {
  name = "iam-readonly"
  role = aws_iam_role.github_actions.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "TerraformIamRefreshReadOnly"
        Effect = "Allow"
        Action = [
          "iam:GetOpenIDConnectProvider",
          "iam:ListOpenIDConnectProviderTags",
          "iam:GetRole",
          "iam:GetRolePolicy",
          "iam:ListAttachedRolePolicies",
          "iam:ListInstanceProfilesForRole",
          "iam:ListRolePolicies",
          "iam:ListRoleTags"
        ]
        Resource = "*"
      }
    ]
  })
}

# Web Function の revision を作るたびに実行ロールを渡すため、アプリの実行ロールに限って PassRole を許す (ADR 0014)。
# IAM の変更なので、この policy は admin creds で手動 apply する (#167 の運用)。
# Ref: https://docs.aws.amazon.com/lambda/latest/dg/web-functions-permissions.html
resource "aws_iam_role_policy" "github_actions_pass_web_function_role" {
  name = "pass-web-function-execution-role"
  role = aws_iam_role.github_actions.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "PassWebFunctionExecutionRole"
        Effect   = "Allow"
        Action   = "iam:PassRole"
        Resource = aws_iam_role.lambda.arn
        Condition = {
          StringEquals = { "iam:PassedToService" = "lambda.amazonaws.com" }
        }
      }
    ]
  })
}

resource "aws_ssm_parameter" "github_actions_role_arn" {
  name  = "/${var.project}/github-actions-role-arn"
  type  = "String"
  value = aws_iam_role.github_actions.arn
}
