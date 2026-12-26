# Unit tests for modules/deploy-role.
#
# mock_provider means no credentials, no network calls to AWS and no real
# resources. Computed values such as ARNs are generated placeholders, so the
# assertions below only read values that come from the module's own logic.

mock_provider "aws" {
  mock_data "aws_partition" {
    defaults = {
      partition = "aws"
    }
  }
}

variables {
  role_name            = "example-app-deploy"
  github_repository    = "example-org/example-app"
  create_oidc_provider = false
  oidc_provider_arn    = "arn:aws:iam::111111111111:oidc-provider/token.actions.githubusercontent.com"
}

run "trust_pins_exact_repo_and_refs" {
  command = plan

  module {
    source = "./modules/deploy-role"
  }

  variables {
    allowed_refs = ["refs/heads/main", "refs/heads/release"]
  }

  assert {
    condition = jsondecode(aws_iam_role.this.assume_role_policy).Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:sub"] == [
      "repo:example-org/example-app:ref:refs/heads/main",
      "repo:example-org/example-app:ref:refs/heads/release",
    ]
    error_message = "The trust policy must list exactly one sub per allowed ref, in the repo:OWNER/REPO:ref:REF form."
  }

  assert {
    condition     = jsondecode(aws_iam_role.this.assume_role_policy).Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:aud"] == "sts.amazonaws.com"
    error_message = "The trust policy must pin aud to sts.amazonaws.com."
  }

  assert {
    condition     = keys(jsondecode(aws_iam_role.this.assume_role_policy).Statement[0].Condition) == ["StringEquals"]
    error_message = "The trust policy must use StringEquals only. StringLike would allow wildcard subjects."
  }

  assert {
    condition     = length(jsondecode(aws_iam_role.this.assume_role_policy).Statement) == 1
    error_message = "The trust policy must hold exactly one statement."
  }

  assert {
    condition     = jsondecode(aws_iam_role.this.assume_role_policy).Statement[0].Action == "sts:AssumeRoleWithWebIdentity"
    error_message = "The role must be assumable through web identity only."
  }

  assert {
    condition     = jsondecode(aws_iam_role.this.assume_role_policy).Statement[0].Principal.Federated == "arn:aws:iam::111111111111:oidc-provider/token.actions.githubusercontent.com"
    error_message = "The trust policy must name the supplied OIDC provider as the only principal."
  }

  assert {
    condition     = !strcontains(aws_iam_role.this.assume_role_policy, "pull_request") && !strcontains(aws_iam_role.this.assume_role_policy, "*")
    error_message = "The trust policy must not mention pull_request or contain any wildcard."
  }
}

run "trust_supports_environments" {
  command = plan

  module {
    source = "./modules/deploy-role"
  }

  variables {
    allowed_refs         = ["refs/heads/main"]
    allowed_environments = ["production"]
  }

  assert {
    condition = output.allowed_subjects == [
      "repo:example-org/example-app:ref:refs/heads/main",
      "repo:example-org/example-app:environment:production",
    ]
    error_message = "Environments must be added as repo:OWNER/REPO:environment:NAME subjects after the ref subjects."
  }
}

run "wildcard_ref_is_rejected" {
  command = plan

  module {
    source = "./modules/deploy-role"
  }

  variables {
    allowed_refs = ["refs/heads/*"]
  }

  expect_failures = [var.allowed_refs]
}

run "wildcard_repository_is_rejected" {
  command = plan

  module {
    source = "./modules/deploy-role"
  }

  variables {
    github_repository = "example-org/*"
  }

  expect_failures = [var.github_repository]
}

run "empty_trust_is_rejected" {
  command = plan

  module {
    source = "./modules/deploy-role"
  }

  variables {
    allowed_refs         = []
    allowed_environments = []
  }

  expect_failures = [var.allowed_refs]
}

run "wildcard_in_config_update_list_is_rejected" {
  command = plan

  module {
    source = "./modules/deploy-role"
  }

  variables {
    lambda_config_function_arns = [
      "arn:aws:lambda:us-east-1:111111111111:function:example-app-ingest",
      "arn:aws:lambda:us-east-1:111111111111:function:example-app-*",
    ]
  }

  expect_failures = [var.lambda_config_function_arns]
}

run "bare_star_in_config_update_list_is_rejected" {
  command = plan

  module {
    source = "./modules/deploy-role"
  }

  variables {
    lambda_config_function_arns = ["*"]
  }

  expect_failures = [var.lambda_config_function_arns]
}

run "provider_inputs_must_not_conflict" {
  command = plan

  module {
    source = "./modules/deploy-role"
  }

  variables {
    create_oidc_provider = true
  }

  expect_failures = [var.oidc_provider_arn]
}

run "no_write_inputs_means_no_inline_policy" {
  command = plan

  module {
    source = "./modules/deploy-role"
  }

  assert {
    condition     = length(aws_iam_role_policy.deploy) == 0
    error_message = "With no write inputs the module must not create the deploy inline policy at all."
  }

  assert {
    condition     = length(aws_iam_role_policy.extra) == 0
    error_message = "With no extra_policy_json the module must not create the extra inline policy."
  }

  assert {
    condition     = length(output.policy_statement_sids) == 0
    error_message = "No statements expected."
  }

  assert {
    condition     = length(aws_iam_openid_connect_provider.github) == 0
    error_message = "The OIDC provider must not be created when an existing ARN is passed."
  }

  assert {
    condition     = aws_iam_role_policy_attachment.readonly[0].policy_arn == "arn:aws:iam::aws:policy/ReadOnlyAccess"
    error_message = "ReadOnlyAccess is attached by default."
  }
}

run "only_statements_with_inputs_are_created" {
  command = plan

  module {
    source = "./modules/deploy-role"
  }

  variables {
    lambda_code_function_arns = ["arn:aws:lambda:us-east-1:111111111111:function:example-app-*"]
    state_bucket_arn          = "arn:aws:s3:::example-terraform-state"
    state_key_prefix          = "example-app/"
  }

  assert {
    condition     = output.policy_statement_sids == ["LambdaCodeDeploy", "TerraformStateWriteAndLock", "TerraformStateList"]
    error_message = "Only the statements whose inputs were given may appear."
  }

  assert {
    condition     = !strcontains(aws_iam_role_policy.deploy[0].policy, "UpdateFunctionConfiguration")
    error_message = "UpdateFunctionConfiguration must be absent when lambda_config_function_arns is empty. Granting code deploy must never imply config change."
  }

  assert {
    condition     = !strcontains(aws_iam_role_policy.deploy[0].policy, "LayerVersion")
    error_message = "Layer actions must be absent when lambda_layer_arns is empty."
  }

  assert {
    condition = [
      for s in jsondecode(aws_iam_role_policy.deploy[0].policy).Statement : s if s.Sid == "TerraformStateWriteAndLock"
      ][0] == {
      Sid      = "TerraformStateWriteAndLock"
      Effect   = "Allow"
      Action   = ["s3:PutObject", "s3:GetObject", "s3:DeleteObject"]
      Resource = ["arn:aws:s3:::example-terraform-state/example-app/*"]
    }
    error_message = "The state statement must grant Put, Get and Delete on the key prefix only."
  }
}

run "full_policy_shape" {
  command = plan

  module {
    source = "./modules/deploy-role"
  }

  variables {
    lambda_code_function_arns   = ["arn:aws:lambda:us-east-1:111111111111:function:example-app-*"]
    lambda_layer_arns           = ["arn:aws:lambda:us-east-1:111111111111:layer:example-app-deps"]
    lambda_config_function_arns = ["arn:aws:lambda:us-east-1:111111111111:function:example-app-ingest"]
    artifact_bucket_arn         = "arn:aws:s3:::example-app-artifacts"
    artifact_prefix             = "lambda/"
    state_bucket_arn            = "arn:aws:s3:::example-terraform-state"
    state_key_prefix            = "example-app/"
    attach_readonly_access      = false
    extra_policy_json           = "{\"Version\":\"2012-10-17\",\"Statement\":[{\"Effect\":\"Allow\",\"Action\":\"cloudwatch:PutMetricAlarm\",\"Resource\":\"arn:aws:cloudwatch:us-east-1:111111111111:alarm:example-app-*\"}]}"
  }

  assert {
    condition = output.policy_statement_sids == [
      "LambdaCodeDeploy",
      "LambdaLayerPublish",
      "LambdaConfigUpdate",
      "ArtifactBucketWrite",
      "TerraformStateWriteAndLock",
      "TerraformStateList",
    ]
    error_message = "All six statements expected, in order."
  }

  assert {
    condition = [
      for s in jsondecode(aws_iam_role_policy.deploy[0].policy).Statement : s if s.Sid == "LambdaConfigUpdate"
      ][0] == {
      Sid      = "LambdaConfigUpdate"
      Effect   = "Allow"
      Action   = ["lambda:UpdateFunctionConfiguration"]
      Resource = ["arn:aws:lambda:us-east-1:111111111111:function:example-app-ingest"]
    }
    error_message = "UpdateFunctionConfiguration must be granted on exactly the enumerated ARNs and nothing else."
  }

  assert {
    condition = length([
      for s in jsondecode(aws_iam_role_policy.deploy[0].policy).Statement : s
      if contains(s.Action, "lambda:UpdateFunctionConfiguration")
    ]) == 1
    error_message = "UpdateFunctionConfiguration must appear in exactly one statement."
  }

  assert {
    condition = [
      for s in jsondecode(aws_iam_role_policy.deploy[0].policy).Statement : s.Action if s.Sid == "LambdaCodeDeploy"
    ][0] == ["lambda:UpdateFunctionCode", "lambda:TagResource", "lambda:UntagResource"]
    error_message = "Unexpected actions in LambdaCodeDeploy."
  }

  assert {
    condition = [
      for s in jsondecode(aws_iam_role_policy.deploy[0].policy).Statement : s if s.Sid == "LambdaLayerPublish"
      ][0] == {
      Sid    = "LambdaLayerPublish"
      Effect = "Allow"
      Action = ["lambda:PublishLayerVersion", "lambda:DeleteLayerVersion"]
      Resource = [
        "arn:aws:lambda:us-east-1:111111111111:layer:example-app-deps",
        "arn:aws:lambda:us-east-1:111111111111:layer:example-app-deps:*",
      ]
    }
    error_message = "The layer statement must cover the layer and its versions, with publish and delete."
  }

  assert {
    condition = [
      for s in jsondecode(aws_iam_role_policy.deploy[0].policy).Statement : s.Resource if s.Sid == "ArtifactBucketWrite"
    ][0] == ["arn:aws:s3:::example-app-artifacts/lambda/*"]
    error_message = "The artifact statement must be limited to the prefix."
  }

  assert {
    condition     = !strcontains(aws_iam_role_policy.deploy[0].policy, "iam:")
    error_message = "The deploy policy must never grant IAM actions."
  }

  assert {
    condition     = alltrue([for s in jsondecode(aws_iam_role_policy.deploy[0].policy).Statement : s.Effect == "Allow" && !contains(s.Action, "*") && !contains(s.Resource, "*")])
    error_message = "No statement may use a bare * action or resource."
  }

  assert {
    condition     = length(aws_iam_role_policy_attachment.readonly) == 0
    error_message = "ReadOnlyAccess must not be attached when attach_readonly_access is false."
  }

  assert {
    condition     = length(aws_iam_role_policy.extra) == 1
    error_message = "extra_policy_json must become its own inline policy."
  }
}

run "creates_provider_when_asked" {
  # apply, against the mock: the provider ARN is computed, so the trust
  # policy is only known after the (mock) apply.
  command = apply

  module {
    source = "./modules/deploy-role"
  }

  variables {
    create_oidc_provider = true
    oidc_provider_arn    = null
  }

  assert {
    condition     = length(aws_iam_openid_connect_provider.github) == 1
    error_message = "The OIDC provider must be created."
  }

  assert {
    condition     = aws_iam_openid_connect_provider.github[0].url == "https://token.actions.githubusercontent.com"
    error_message = "Wrong issuer URL."
  }

  assert {
    condition     = aws_iam_openid_connect_provider.github[0].client_id_list == toset(["sts.amazonaws.com"])
    error_message = "The provider audience must be sts.amazonaws.com only."
  }

  assert {
    condition     = jsondecode(aws_iam_role.this.assume_role_policy).Statement[0].Principal.Federated == aws_iam_openid_connect_provider.github[0].arn
    error_message = "The role must trust the provider this module created."
  }

  assert {
    condition     = jsondecode(aws_iam_role.this.assume_role_policy).Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:sub"] == ["repo:example-org/example-app:ref:refs/heads/main"]
    error_message = "The default trust is the main branch of the one repository."
  }
}
