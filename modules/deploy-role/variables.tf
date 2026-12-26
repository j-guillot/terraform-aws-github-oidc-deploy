# ─── Identity and trust ──────────────────────────────────────────────────────

variable "role_name" {
  description = "Name of the IAM role that GitHub Actions assumes to deploy."
  type        = string

  validation {
    condition     = can(regex("^[A-Za-z0-9+=,.@_-]{1,57}$", var.role_name))
    error_message = "role_name must be 1 to 57 characters of [A-Za-z0-9+=,.@_-]. The limit is 57, not 64, because inline policy names are derived from it."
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
  description = "Full git refs whose workflow runs may assume the role, for example [\"refs/heads/main\"]. Each becomes an exact `repo:OWNER/REPO:ref:<ref>` subject. No wildcards. Note that a job which declares a GitHub environment presents an environment subject instead of a ref subject, so list that environment in allowed_environments."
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
  description = "GitHub environment names whose jobs may assume the role. Each becomes an exact `repo:OWNER/REPO:environment:<name>` subject. Protect these environments in GitHub (required reviewers, branch restrictions), because the environment subject carries no ref."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for e in var.allowed_environments : can(regex("^[^*?:[:space:]]+$", e))])
    error_message = "Environment names must not contain *, ?, colons or whitespace."
  }
}

variable "create_oidc_provider" {
  description = "Create the GitHub OIDC identity provider in this account. An account can hold only one provider per URL, so set this to false and pass oidc_provider_arn if the account already has one."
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

# ─── Read access ─────────────────────────────────────────────────────────────

variable "attach_readonly_access" {
  description = "Attach the AWS managed ReadOnlyAccess policy. `terraform plan` refreshes every resource in state, so the role must be able to read every resource type the stack manages. Set to false only if you supply narrower read permissions through extra_policy_json."
  type        = bool
  default     = true
}

# ─── Lambda code deploy ──────────────────────────────────────────────────────

variable "lambda_code_function_arns" {
  description = "Function ARNs or ARN patterns the role may deploy code to (lambda:UpdateFunctionCode, TagResource, UntagResource). Wildcards are allowed here, for example arn:aws:lambda:us-east-1:111111111111:function:myapp-*. Empty omits the statement."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for a in var.lambda_code_function_arns : can(regex("^arn:[a-z-]+:lambda:[a-z0-9-]+:[0-9]{12}:function:.+$", a))])
    error_message = "Each entry must be a Lambda function ARN or ARN pattern with an explicit region and 12-digit account ID."
  }
}

variable "lambda_layer_arns" {
  description = "Layer ARNs or ARN patterns, without a version suffix, that the role may publish and delete versions of (lambda:PublishLayerVersion, DeleteLayerVersion). The module grants both the layer ARN and `<arn>:*`, because PublishLayerVersion is authorized on the layer and DeleteLayerVersion on the layer version. Empty omits the statement."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for a in var.lambda_layer_arns : can(regex("^arn:[a-z-]+:lambda:[a-z0-9-]+:[0-9]{12}:layer:[^:]+$", a))])
    error_message = "Each entry must be a Lambda layer ARN or ARN pattern with an explicit region and 12-digit account ID, and no :version suffix."
  }
}

variable "lambda_config_function_arns" {
  description = "Exact function ARNs the role may change the configuration of (lambda:UpdateFunctionConfiguration: environment variables, layers, memory, timeout). Enumerate one function at a time. Wildcards are rejected. List a function here only if its environment holds no secrets, because whatever the CI run believes the environment should be will overwrite what is live. Empty omits the statement."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for a in var.lambda_config_function_arns : !strcontains(a, "*") && !strcontains(a, "?")])
    error_message = "lambda_config_function_arns must not contain * or ? wildcards. Enumerate each function ARN explicitly. See the README section \"Code deploy and config change are different permissions\"."
  }

  validation {
    condition     = alltrue([for a in var.lambda_config_function_arns : can(regex("^arn:[a-z-]+:lambda:[a-z0-9-]+:[0-9]{12}:function:[A-Za-z0-9_-]+$", a))])
    error_message = "Each entry must be a complete, unqualified Lambda function ARN: arn:aws:lambda:REGION:ACCOUNT_ID:function:NAME."
  }
}

# ─── S3: build artifacts and Terraform state ─────────────────────────────────

variable "artifact_bucket_arn" {
  description = "ARN of the S3 bucket the workflow uploads build artifacts (zips) to. Grants s3:PutObject and s3:GetObject under artifact_prefix. Null omits the statement."
  type        = string
  default     = null

  validation {
    condition     = var.artifact_bucket_arn == null || can(regex("^arn:[a-z-]+:s3:::[a-z0-9.-]{3,63}$", var.artifact_bucket_arn))
    error_message = "artifact_bucket_arn must be a bucket ARN such as arn:aws:s3:::my-artifacts, with no key or wildcard."
  }
}

variable "artifact_prefix" {
  description = "Key prefix inside the artifact bucket that the role may write to, for example \"lambda/\". Empty means the whole bucket."
  type        = string
  default     = ""

  validation {
    condition     = !strcontains(var.artifact_prefix, "*") && !startswith(var.artifact_prefix, "/")
    error_message = "artifact_prefix must not contain * or start with a slash. The module appends the trailing wildcard itself."
  }
}

variable "state_bucket_arn" {
  description = "ARN of the S3 bucket holding the Terraform state this role applies. Grants s3:PutObject, GetObject and DeleteObject under state_key_prefix (state write plus the native S3 lockfile used by `use_lockfile = true`) and s3:ListBucket on the bucket. Null omits both statements."
  type        = string
  default     = null

  validation {
    condition     = var.state_bucket_arn == null || can(regex("^arn:[a-z-]+:s3:::[a-z0-9.-]{3,63}$", var.state_bucket_arn))
    error_message = "state_bucket_arn must be a bucket ARN such as arn:aws:s3:::my-terraform-state, with no key or wildcard."
  }
}

variable "state_key_prefix" {
  description = "Key prefix of the state objects this role may write, for example \"prod/\" for a backend key of prod/terraform.tfstate. The lockfile is written next to the state object as <key>.tflock, so the prefix covers both. Empty means every key in the bucket, which is rarely what you want when the bucket holds state for other stacks."
  type        = string
  default     = ""

  validation {
    condition     = !strcontains(var.state_key_prefix, "*") && !startswith(var.state_key_prefix, "/")
    error_message = "state_key_prefix must not contain * or start with a slash. The module appends the trailing wildcard itself."
  }
}

# ─── Escape hatch and role settings ──────────────────────────────────────────

variable "extra_policy_json" {
  description = "A complete IAM policy document (JSON string) attached as a second inline policy, for permissions this module does not model, such as alarms or a single published object. Keep it as narrow as the rest of the role. Null attaches nothing."
  type        = string
  default     = null

  validation {
    condition     = var.extra_policy_json == null || can(jsondecode(var.extra_policy_json).Statement)
    error_message = "extra_policy_json must be valid JSON with a top-level Statement."
  }
}

variable "max_session_duration" {
  description = "Maximum session duration for the role, in seconds. The workflow can request less."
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
