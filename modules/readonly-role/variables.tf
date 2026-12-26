variable "role_name" {
  description = "Name of the read-only IAM role that GitHub Actions assumes in this (secondary) account."
  type        = string

  validation {
    condition     = can(regex("^[A-Za-z0-9+=,.@_-]{1,53}$", var.role_name))
    error_message = "role_name must be 1 to 53 characters of [A-Za-z0-9+=,.@_-]. The limit is 53, not 64, because the inline policy name is derived from it."
  }
}

variable "github_repository" {
  description = "The one repository allowed to assume the role, as OWNER/REPO. No wildcards."
  type        = string

  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.github_repository))
    error_message = "github_repository must be exactly OWNER/REPO with no wildcards."
  }
}

variable "allowed_refs" {
  description = "Full git refs whose workflow runs may assume the role, for example [\"refs/heads/main\"]. Each becomes an exact `repo:OWNER/REPO:ref:<ref>` subject. No wildcards. Keep this identical to the deploy role's list, since the same job assumes both."
  type        = list(string)
  default     = ["refs/heads/main"]

  validation {
    condition     = alltrue([for r in var.allowed_refs : can(regex("^refs/(heads|tags)/[^*?[:space:]]+$", r))])
    error_message = "Each ref must be a full ref such as refs/heads/main or refs/tags/v1.2.3, with no * or ? wildcards."
  }

  validation {
    condition     = length(var.allowed_refs) + length(var.allowed_environments) > 0
    error_message = "Set at least one of allowed_refs or allowed_environments. An empty trust policy condition would be meaningless."
  }
}

variable "allowed_environments" {
  description = "GitHub environment names whose jobs may assume the role. Each becomes an exact `repo:OWNER/REPO:environment:<name>` subject."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for e in var.allowed_environments : can(regex("^[^*?:[:space:]]+$", e))])
    error_message = "Environment names must not contain *, ?, colons or whitespace."
  }
}

variable "create_oidc_provider" {
  description = "Create the GitHub OIDC identity provider in this account. OIDC providers are per account, so each secondary account needs its own. Set to false and pass oidc_provider_arn if the account already has one."
  type        = bool
  default     = true
}

variable "oidc_provider_arn" {
  description = "ARN of an existing GitHub OIDC provider (token.actions.githubusercontent.com) in this account. Required when create_oidc_provider is false, and must be null when it is true."
  type        = string
  default     = null

  validation {
    condition     = var.create_oidc_provider != (var.oidc_provider_arn != null)
    error_message = "Set exactly one: create_oidc_provider = true with no oidc_provider_arn, or create_oidc_provider = false with an oidc_provider_arn."
  }
}

variable "extra_read_actions" {
  description = "Additional read-only IAM actions to allow on extra_read_resources, for the few read APIs the AWS managed ReadOnlyAccess policy does not cover. Only actions whose name starts with Get, List, Describe, BatchGet, Head, Search, View or Lookup are accepted, and service or action wildcards are rejected. Empty creates no inline policy."
  type        = list(string)
  default     = []

  validation {
    condition = alltrue([
      for a in var.extra_read_actions :
      can(regex("^[a-z0-9-]+:(Get|List|Describe|BatchGet|Head|Search|View|Lookup)[A-Za-z0-9]*$", a))
    ])
    error_message = "extra_read_actions accepts only explicit read actions (service:Get..., List..., Describe..., BatchGet..., Head..., Search..., View..., Lookup...) with no wildcards. This role must stay read-only."
  }
}

variable "extra_read_resources" {
  description = "Resource ARNs that extra_read_actions apply to."
  type        = list(string)
  default     = ["*"]

  validation {
    condition     = length(var.extra_read_resources) > 0
    error_message = "extra_read_resources must not be empty."
  }
}

variable "max_session_duration" {
  description = "Maximum session duration for the role, in seconds."
  type        = number
  default     = 3600

  validation {
    condition     = var.max_session_duration >= 3600 && var.max_session_duration <= 43200
    error_message = "max_session_duration must be between 3600 and 43200 seconds."
  }
}

variable "permissions_boundary_arn" {
  description = "Optional permissions boundary policy ARN for the role."
  type        = string
  default     = null
}

variable "tags" {
  description = "Tags applied to the role and, if created, the OIDC provider."
  type        = map(string)
  default     = {}
}
