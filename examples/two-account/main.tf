# Two accounts, one repository.
#
#   111111111111  primary    The workload lives here. CI deploys Lambda code.
#   222222222222  secondary  Holds a few resources the same Terraform stack
#                            manages through a provider alias. CI only needs
#                            to refresh them.
#
# A person with admin access to both accounts applies this configuration.
# CI never applies it: the deploy role it creates cannot edit IAM, its own
# included. See "A role cannot widen itself" in the README.

provider "aws" {
  region              = "us-east-1"
  profile             = "primary-admin"
  allowed_account_ids = ["111111111111"]
}

provider "aws" {
  alias               = "secondary"
  region              = "us-east-1"
  profile             = "secondary-admin"
  allowed_account_ids = ["222222222222"]
}

locals {
  github_repository = "example-org/example-app"
  allowed_refs      = ["refs/heads/main"]

  primary_account = "111111111111"
  region          = "us-east-1"
  lambda_arn_base = "arn:aws:lambda:${local.region}:${local.primary_account}"
}

module "deploy_role" {
  source = "../../modules/deploy-role"

  role_name         = "example-app-deploy"
  github_repository = local.github_repository
  allowed_refs      = local.allowed_refs

  # Code may go to any function of this app.
  lambda_code_function_arns = ["${local.lambda_arn_base}:function:example-app-*"]
  lambda_layer_arns         = ["${local.lambda_arn_base}:layer:example-app-deps"]

  # Configuration may change on exactly these two. Both attach the layer, so
  # publishing a new layer version forces a configuration update to repoint
  # them. Neither holds a secret in its environment. The app's other
  # functions do, and are left out on purpose.
  lambda_config_function_arns = [
    "${local.lambda_arn_base}:function:example-app-ingest",
    "${local.lambda_arn_base}:function:example-app-report",
  ]

  artifact_bucket_arn = "arn:aws:s3:::example-app-artifacts"
  artifact_prefix     = "lambda/"

  state_bucket_arn = "arn:aws:s3:::example-terraform-state"
  state_key_prefix = "example-app/"
}

module "secondary_readonly" {
  source = "../../modules/readonly-role"

  providers = {
    aws = aws.secondary
  }

  role_name         = "example-app-deploy-readonly"
  github_repository = local.github_repository
  allowed_refs      = local.allowed_refs
}
