# A deploy role for GitHub Actions, assumed through OIDC, with no stored keys.
#
# The scope is deliberately narrow: read everything (so plan can refresh the
# stack), write only what a code deploy needs. It cannot touch IAM, including
# its own policies. See the README for the reasoning behind each statement.

data "aws_partition" "current" {}

locals {
  oidc_host = "token.actions.githubusercontent.com"

  oidc_provider_arn = var.create_oidc_provider ? aws_iam_openid_connect_provider.github[0].arn : var.oidc_provider_arn

  # Exact subjects, matched with StringEquals. A token minted for a pull
  # request build carries `repo:OWNER/REPO:pull_request` and matches none of
  # these, so it cannot assume the role even from inside the same repository.
  allowed_subjects = concat(
    [for ref in var.allowed_refs : "repo:${var.github_repository}:ref:${ref}"],
    [for env in var.allowed_environments : "repo:${var.github_repository}:environment:${env}"],
  )

  artifact_bucket_arn = var.artifact_bucket_arn == null ? "" : var.artifact_bucket_arn
  state_bucket_arn    = var.state_bucket_arn == null ? "" : var.state_bucket_arn

  # Every statement the module can emit, each with the condition that enables
  # it. Only enabled statements reach the policy, so an unused input leaves no
  # empty or placeholder grant behind.
  candidate_statements = [
    {
      enabled = length(var.lambda_code_function_arns) > 0
      statement = {
        Sid    = "LambdaCodeDeploy"
        Effect = "Allow"
        Action = [
          "lambda:UpdateFunctionCode",
          "lambda:TagResource",
          "lambda:UntagResource",
        ]
        Resource = var.lambda_code_function_arns
      }
    },
    {
      # Replacing a layer publishes a new version and then deletes the old
      # one. Without DeleteLayerVersion the apply fails halfway, after the
      # new version already exists.
      enabled = length(var.lambda_layer_arns) > 0
      statement = {
        Sid    = "LambdaLayerPublish"
        Effect = "Allow"
        Action = [
          "lambda:PublishLayerVersion",
          "lambda:DeleteLayerVersion",
        ]
        Resource = flatten([for arn in var.lambda_layer_arns : [arn, "${arn}:*"]])
      }
    },
    {
      # Configuration is a different IAM action from code, and the dangerous
      # one: it rewrites the function's whole environment. This list is
      # enumerated and validated to hold no wildcards. If a deploy fails with
      # AccessDenied on UpdateFunctionConfiguration for a function that is
      # not listed, do not widen this first. Compare the variables the CI run
      # used against the live configuration, and check whether that function
      # holds a secret. If it does, the denial is doing its job.
      enabled = length(var.lambda_config_function_arns) > 0
      statement = {
        Sid      = "LambdaConfigUpdate"
        Effect   = "Allow"
        Action   = ["lambda:UpdateFunctionConfiguration"]
        Resource = var.lambda_config_function_arns
      }
    },
    {
      enabled = var.artifact_bucket_arn != null
      statement = {
        Sid      = "ArtifactBucketWrite"
        Effect   = "Allow"
        Action   = ["s3:PutObject", "s3:GetObject"]
        Resource = ["${local.artifact_bucket_arn}/${var.artifact_prefix}*"]
      }
    },
    {
      # terraform apply writes the new state object and, with the S3 backend's
      # `use_lockfile = true`, creates and deletes a <key>.tflock object next
      # to it. ReadOnlyAccess grants none of the three write actions.
      enabled = var.state_bucket_arn != null
      statement = {
        Sid      = "TerraformStateWriteAndLock"
        Effect   = "Allow"
        Action   = ["s3:PutObject", "s3:GetObject", "s3:DeleteObject"]
        Resource = ["${local.state_bucket_arn}/${var.state_key_prefix}*"]
      }
    },
    {
      # Already covered by ReadOnlyAccess when that is attached. Granted here
      # as well so the backend still works with attach_readonly_access = false.
      enabled = var.state_bucket_arn != null
      statement = {
        Sid      = "TerraformStateList"
        Effect   = "Allow"
        Action   = ["s3:ListBucket"]
        Resource = [local.state_bucket_arn]
      }
    },
  ]

  statements = [for c in local.candidate_statements : c.statement if c.enabled]
}

resource "aws_iam_openid_connect_provider" "github" {
  count = var.create_oidc_provider ? 1 : 0

  url            = "https://${local.oidc_host}"
  client_id_list = ["sts.amazonaws.com"]

  # No thumbprint_list. The argument is optional in the AWS provider versions
  # this module allows (checked with terraform validate against 6.0.0), and
  # IAM is documented to verify this issuer against its own trusted root CAs
  # instead of a configured thumbprint.

  tags = var.tags
}

resource "aws_iam_role" "this" {
  name                 = var.role_name
  description          = "GitHub Actions deploy role for ${var.github_repository}, assumed through OIDC"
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
  count = var.attach_readonly_access ? 1 : 0

  role       = aws_iam_role.this.name
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/ReadOnlyAccess"
}

resource "aws_iam_role_policy" "deploy" {
  count = length(local.statements) > 0 ? 1 : 0

  name = "${var.role_name}-deploy"
  role = aws_iam_role.this.id

  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = local.statements
  })
}

resource "aws_iam_role_policy" "extra" {
  count = var.extra_policy_json != null ? 1 : 0

  name = "${var.role_name}-extra"
  role = aws_iam_role.this.id

  policy = var.extra_policy_json
}
