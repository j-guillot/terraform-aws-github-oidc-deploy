# A read-only role for the accounts a deploy only touches through refresh.
#
# Terraform refreshes every resource in state on each plan and apply, in every
# account a provider alias points at. A stack whose default provider deploys
# to account A but which also manages a few resources in account B needs a
# working credential for B on every run, even when nothing in B changes.
# Without one the run fails before it ships anything.
#
# This role is that credential: enough to refresh, nothing more. A real change
# to the secondary account then fails with AccessDenied in CI and has to be
# applied by a person with a real admin profile, which is the intent.

data "aws_partition" "current" {}

locals {
  oidc_host = "token.actions.githubusercontent.com"

  oidc_provider_arn = var.create_oidc_provider ? aws_iam_openid_connect_provider.github[0].arn : var.oidc_provider_arn

  allowed_subjects = concat(
    [for ref in var.allowed_refs : "repo:${var.github_repository}:ref:${ref}"],
    [for env in var.allowed_environments : "repo:${var.github_repository}:environment:${env}"],
  )
}

resource "aws_iam_openid_connect_provider" "github" {
  count = var.create_oidc_provider ? 1 : 0

  url            = "https://${local.oidc_host}"
  client_id_list = ["sts.amazonaws.com"]

  tags = var.tags
}

resource "aws_iam_role" "this" {
  name                 = var.role_name
  description          = "GitHub Actions read-only role for ${var.github_repository}, assumed through OIDC"
  max_session_duration = var.max_session_duration
  permissions_boundary = var.permissions_boundary_arn

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "GitHubOIDCPinnedSubjects"
      Effect    = "Allow"
      Principal = { Federated = local.oidc_provider_arn }
      Action    = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals = {
          "${local.oidc_host}:sub" = local.allowed_subjects
          "${local.oidc_host}:aud" = "sts.amazonaws.com"
        }
      }
    }]
  })

  tags = var.tags
}

resource "aws_iam_role_policy_attachment" "readonly" {
  role       = aws_iam_role.this.name
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/ReadOnlyAccess"
}

resource "aws_iam_role_policy" "extra_read" {
  count = length(var.extra_read_actions) > 0 ? 1 : 0

  name = "${var.role_name}-extra-read"
  role = aws_iam_role.this.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid      = "ExtraReadOnly"
      Effect   = "Allow"
      Action   = var.extra_read_actions
      Resource = var.extra_read_resources
    }]
  })
}
