terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.0.0"
    }
  }

  # Keep the state of these roles apart from the state the deploy role can
  # write. The deploy role cannot change IAM, so it has no business holding
  # write access to the state that describes its own permissions.
  #
  # backend "s3" {
  #   bucket       = "example-terraform-state"
  #   key          = "bootstrap/github-oidc.tfstate"
  #   region       = "us-east-1"
  #   use_lockfile = true
  # }
}
