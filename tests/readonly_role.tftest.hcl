# Unit tests for modules/readonly-role. Same mock setup as deploy_role.

mock_provider "aws" {
  mock_data "aws_partition" {
    defaults = {
      partition = "aws"
    }
  }
}

variables {
  role_name            = "example-app-deploy-readonly"
  github_repository    = "example-org/example-app"
  create_oidc_provider = false
  oidc_provider_arn    = "arn:aws:iam::222222222222:oidc-provider/token.actions.githubusercontent.com"
}

run "trust_is_pinned_like_the_deploy_role" {
  command = plan

  module {
    source = "./modules/readonly-role"
  }

  variables {
    allowed_refs         = ["refs/heads/main"]
    allowed_environments = ["production"]
  }

  assert {
    condition = jsondecode(aws_iam_role.this.assume_role_policy).Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:sub"] == [
      "repo:example-org/example-app:ref:refs/heads/main",
      "repo:example-org/example-app:environment:production",
    ]
    error_message = "The trust policy must hold the exact ref and environment subjects."
  }

  assert {
    condition     = jsondecode(aws_iam_role.this.assume_role_policy).Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:aud"] == "sts.amazonaws.com"
    error_message = "The trust policy must pin aud to sts.amazonaws.com."
  }

  assert {
    condition     = keys(jsondecode(aws_iam_role.this.assume_role_policy).Statement[0].Condition) == ["StringEquals"]
    error_message = "The trust policy must use StringEquals only."
  }
}

run "no_write_statements_by_default" {
  command = plan

  module {
    source = "./modules/readonly-role"
  }

  assert {
    condition     = length(aws_iam_role_policy.extra_read) == 0
    error_message = "With no extra_read_actions the role must carry no inline policy at all."
  }

  assert {
    condition     = aws_iam_role_policy_attachment.readonly.policy_arn == "arn:aws:iam::aws:policy/ReadOnlyAccess"
    error_message = "The only managed policy must be the AWS managed ReadOnlyAccess."
  }
}

run "extra_actions_stay_read_only" {
  command = plan

  module {
    source = "./modules/readonly-role"
  }

  variables {
    extra_read_actions   = ["bcm-data-exports:GetExport", "bcm-data-exports:ListTagsForResource"]
    extra_read_resources = ["arn:aws:bcm-data-exports:us-east-1:222222222222:export/*"]
  }

  assert {
    condition     = length(jsondecode(aws_iam_role_policy.extra_read[0].policy).Statement) == 1
    error_message = "Exactly one inline statement expected."
  }

  assert {
    condition = alltrue([
      for a in jsondecode(aws_iam_role_policy.extra_read[0].policy).Statement[0].Action :
      can(regex("^[a-z0-9-]+:(Get|List|Describe|BatchGet|Head|Search|View|Lookup)", a))
    ])
    error_message = "Every inline action must be a read action."
  }

  assert {
    condition     = jsondecode(aws_iam_role_policy.extra_read[0].policy).Statement[0].Action == ["bcm-data-exports:GetExport", "bcm-data-exports:ListTagsForResource"]
    error_message = "The inline statement must hold exactly the requested actions."
  }

  assert {
    condition     = jsondecode(aws_iam_role_policy.extra_read[0].policy).Statement[0].Resource == ["arn:aws:bcm-data-exports:us-east-1:222222222222:export/*"]
    error_message = "The inline statement must be scoped to the requested resources."
  }
}

run "write_action_is_rejected" {
  command = plan

  module {
    source = "./modules/readonly-role"
  }

  variables {
    extra_read_actions = ["s3:GetObject", "s3:PutObject"]
  }

  expect_failures = [var.extra_read_actions]
}

run "action_wildcard_is_rejected" {
  command = plan

  module {
    source = "./modules/readonly-role"
  }

  variables {
    extra_read_actions = ["s3:*"]
  }

  expect_failures = [var.extra_read_actions]
}

run "read_prefix_wildcard_is_rejected" {
  command = plan

  module {
    source = "./modules/readonly-role"
  }

  variables {
    extra_read_actions = ["s3:Get*"]
  }

  expect_failures = [var.extra_read_actions]
}

run "wildcard_ref_is_rejected" {
  command = plan

  module {
    source = "./modules/readonly-role"
  }

  variables {
    allowed_refs = ["refs/heads/*"]
  }

  expect_failures = [var.allowed_refs]
}
