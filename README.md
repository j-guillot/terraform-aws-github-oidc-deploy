# terraform-aws-github-oidc-deploy

Terraform modules and an example workflow for deploying to AWS from GitHub Actions with OIDC, across more than one AWS account, using a deploy role that is deliberately narrow.

## What this is and who it is for

This is for an engineer who runs `terraform apply` from GitHub Actions to ship Lambda code, and wants the CI role to be able to do that and very little else.

It contains:

- `modules/deploy-role`: the role CI assumes in the account it deploys to. Trust is pinned to one repository and an exact list of refs. It can read the stack, push function code and layer versions, upload artifacts, and write Terraform state. It can change function configuration only on functions you list one by one. It cannot touch IAM.
- `modules/readonly-role`: a read-only role for every other account the same Terraform stack touches through a provider alias.
- `examples/two-account`: a root configuration that creates both roles.
- `examples/workflows/deploy.yml`: a workflow that assumes both roles in one job and keeps their credentials from overriding each other.

Plenty of modules create a GitHub OIDC role. This one exists for the parts that are easy to get wrong after that: the split between code deploy and configuration change, the permissions `terraform apply` needs beyond read-only, and handling two accounts in one job. It is a generalized extraction of a pipeline that runs in production, and each design choice below is tied to the failure it prevents.

It is not a general CI role. It assumes Lambda functions deployed by Terraform from zips in S3, with an S3 backend. Anything else goes through `extra_policy_json` or a fork.

## Quick start

Requirements: Terraform 1.10 or newer, AWS provider 6.0 or newer.

1. With admin credentials for each account, create the roles. Start from `examples/two-account`, or call the modules directly:

   ```hcl
   module "deploy_role" {
     source = "github.com/j-guillot/terraform-aws-github-oidc-deploy//modules/deploy-role?ref=COMMIT_SHA"

     role_name         = "example-app-deploy"
     github_repository = "example-org/example-app"
     allowed_refs      = ["refs/heads/main"]

     lambda_code_function_arns = ["arn:aws:lambda:us-east-1:111111111111:function:example-app-*"]
     lambda_layer_arns         = ["arn:aws:lambda:us-east-1:111111111111:layer:example-app-deps"]

     # Exact ARNs only. A wildcard here fails validation.
     lambda_config_function_arns = [
       "arn:aws:lambda:us-east-1:111111111111:function:example-app-ingest",
     ]

     artifact_bucket_arn = "arn:aws:s3:::example-app-artifacts"
     artifact_prefix     = "lambda/"
     state_bucket_arn    = "arn:aws:s3:::example-terraform-state"
     state_key_prefix    = "example-app/"
   }

   module "secondary_readonly" {
     source    = "github.com/j-guillot/terraform-aws-github-oidc-deploy//modules/readonly-role?ref=COMMIT_SHA"
     providers = { aws = aws.secondary }

     role_name         = "example-app-deploy-readonly"
     github_repository = "example-org/example-app"
     allowed_refs      = ["refs/heads/main"]
   }
   ```

   Replace `OWNER` with wherever you host this repository, and pin `ref` to a commit.

2. An AWS account can hold one OIDC provider per issuer URL. If the account already has the GitHub provider, set `create_oidc_provider = false` and pass its ARN as `oidc_provider_arn`.

3. Copy `examples/workflows/deploy.yml` into your application repository as `.github/workflows/deploy.yml`. Replace the account IDs, role names, region, bucket and working directory.

4. In the Terraform configuration that the workflow applies, select credentials by profile name, matching the profiles the workflow writes:

   ```hcl
   provider "aws" {
     region  = "us-east-1"
     profile = "primary"
   }

   provider "aws" {
     alias   = "secondary"
     region  = "us-east-1"
     profile = "secondary"
   }

   terraform {
     backend "s3" {
       bucket       = "example-terraform-state"
       key          = "example-app/terraform.tfstate"
       region       = "us-east-1"
       use_lockfile = true
     }
   }
   ```

5. Run the workflow from the Actions tab on `main`.

Keep the configuration that creates these roles in its own state, applied by a person. See [A role cannot widen itself](#6-a-role-cannot-widen-itself).

## Module: deploy-role

### Inputs

| Name | Type | Default | Description |
|---|---|---|---|
| `role_name` | `string` | required | Name of the role. At most 57 characters, because inline policy names are derived from it. |
| `github_repository` | `string` | required | The one repository allowed to assume the role, as `OWNER/REPO`. No wildcards. |
| `allowed_refs` | `list(string)` | `["refs/heads/main"]` | Full git refs whose runs may assume the role. Each becomes an exact `repo:OWNER/REPO:ref:<ref>` subject. No wildcards. |
| `allowed_environments` | `list(string)` | `[]` | GitHub environment names whose jobs may assume the role. Each becomes an exact `repo:OWNER/REPO:environment:<name>` subject. |
| `create_oidc_provider` | `bool` | `true` | Create the GitHub OIDC provider in this account. |
| `oidc_provider_arn` | `string` | `null` | ARN of an existing GitHub OIDC provider. Required when `create_oidc_provider` is false, and must be null when it is true. |
| `attach_readonly_access` | `bool` | `true` | Attach the AWS managed `ReadOnlyAccess` policy, which `terraform plan` needs to refresh the stack. |
| `lambda_code_function_arns` | `list(string)` | `[]` | Function ARNs or patterns that may receive code: `UpdateFunctionCode`, `TagResource`, `UntagResource`. Wildcards allowed. |
| `lambda_layer_arns` | `list(string)` | `[]` | Layer ARNs or patterns, without a version suffix: `PublishLayerVersion`, `DeleteLayerVersion`. The module grants the ARN and `<arn>:*`. |
| `lambda_config_function_arns` | `list(string)` | `[]` | Exact function ARNs that may receive `UpdateFunctionConfiguration`. Any `*` or `?` fails validation. |
| `artifact_bucket_arn` | `string` | `null` | Bucket for build artifacts. Grants `s3:PutObject` and `s3:GetObject` under `artifact_prefix`. |
| `artifact_prefix` | `string` | `""` | Key prefix inside the artifact bucket. Empty means the whole bucket. |
| `state_bucket_arn` | `string` | `null` | Terraform state bucket. Grants `s3:PutObject`, `GetObject`, `DeleteObject` under `state_key_prefix`, and `s3:ListBucket` on the bucket. |
| `state_key_prefix` | `string` | `""` | Key prefix of the state this role may write, for example `example-app/`. Empty means every key in the bucket. |
| `extra_policy_json` | `string` | `null` | A complete IAM policy document attached as a second inline policy, for permissions the module does not model. |
| `max_session_duration` | `number` | `3600` | Maximum session duration in seconds. |
| `permissions_boundary_arn` | `string` | `null` | Optional permissions boundary. |
| `tags` | `map(string)` | `{}` | Tags for the role and, if created, the OIDC provider. |

A statement is created only when its input is set. With no write inputs, the module creates no inline policy at all.

### Outputs

| Name | Description |
|---|---|
| `role_arn` | ARN of the deploy role. Use as `role-to-assume`. |
| `role_name` | Name of the deploy role. |
| `oidc_provider_arn` | ARN of the OIDC provider the role trusts, created or passed in. |
| `allowed_subjects` | The exact OIDC subject strings the trust policy accepts. |
| `policy_statement_sids` | Sids of the statements present in the inline deploy policy. |

## Module: readonly-role

### Inputs

| Name | Type | Default | Description |
|---|---|---|---|
| `role_name` | `string` | required | Name of the role. At most 53 characters. |
| `github_repository` | `string` | required | The one repository allowed to assume the role, as `OWNER/REPO`. No wildcards. |
| `allowed_refs` | `list(string)` | `["refs/heads/main"]` | Same meaning as in `deploy-role`. Keep the two lists identical, since one job assumes both roles. |
| `allowed_environments` | `list(string)` | `[]` | Same meaning as in `deploy-role`. |
| `create_oidc_provider` | `bool` | `true` | Create the GitHub OIDC provider in this account. Providers are per account, so each secondary account needs its own. |
| `oidc_provider_arn` | `string` | `null` | ARN of an existing GitHub OIDC provider in this account. |
| `extra_read_actions` | `list(string)` | `[]` | Extra read actions for APIs that `ReadOnlyAccess` does not cover. Only names starting with `Get`, `List`, `Describe`, `BatchGet`, `Head`, `Search`, `View` or `Lookup` pass validation. No wildcards. |
| `extra_read_resources` | `list(string)` | `["*"]` | Resources that `extra_read_actions` apply to. |
| `max_session_duration` | `number` | `3600` | Maximum session duration in seconds. |
| `permissions_boundary_arn` | `string` | `null` | Optional permissions boundary. |
| `tags` | `map(string)` | `{}` | Tags for the role and, if created, the OIDC provider. |

The role always has the AWS managed `ReadOnlyAccess` policy attached. Note that `ReadOnlyAccess` can read data, such as S3 objects, and not only resource metadata. If that is too broad for a secondary account, add a permissions boundary.

### Outputs

| Name | Description |
|---|---|
| `role_arn` | ARN of the read-only role. Use as `role-to-assume` for the secondary account. |
| `role_name` | Name of the read-only role. |
| `oidc_provider_arn` | ARN of the OIDC provider the role trusts, created or passed in. |
| `allowed_subjects` | The exact OIDC subject strings the trust policy accepts. |

## Why it is built this way

Each item is a failure this layout prevents.

### 1. A pull request build must not be able to assume the deploy role

Failure: the trust policy matches on the repository alone, for example `repo:OWNER/REPO:*`. Every workflow run in the repository can then assume the deploy role, including runs triggered by a pull request, where the code being executed has not been reviewed.

The trust policy here uses `StringEquals` on the full subject, `repo:OWNER/REPO:ref:refs/heads/main`, and on `aud = sts.amazonaws.com`. A token from a pull request build carries a different subject (`repo:OWNER/REPO:pull_request`) and is refused by STS. `allowed_refs` takes a list of exact refs, and both modules reject `*` and `?` in refs and in the repository name.

Two things to know:

- A job that declares `environment:` presents `repo:OWNER/REPO:environment:NAME` as its subject, not the ref form. If your deploy job uses an environment, list it in `allowed_environments`. The environment subject carries no ref, so restrict which branches can deploy to that environment in GitHub.
- The subject formats above are GitHub's defaults. If your organization or repository customizes the OIDC subject claim, these modules will not match it.

### 2. Code deploy and config change are different permissions

Failure: the role is granted `lambda:Update*` or `lambda:UpdateFunctionConfiguration` on a wildcard. `UpdateFunctionConfiguration` replaces a function's environment variables as a whole. In a typical setup, secrets reach functions as Terraform variables, and CI supplies those variables from repository secrets. If one of those CI values is missing or has gone stale, the plan shows an environment change, the apply runs it, and the live secret is replaced with an empty or outdated value. The deploy reports success.

So the two actions are granted separately:

- `lambda:UpdateFunctionCode`, plus `TagResource` and `UntagResource`, on name patterns (`lambda_code_function_arns`). `PublishLayerVersion` and `DeleteLayerVersion` on layer patterns (`lambda_layer_arns`). Shipping new code to any function in the application is the point of the role.
- `lambda:UpdateFunctionConfiguration` only on `lambda_config_function_arns`, which must be complete function ARNs. Variable validation rejects any entry containing `*` or `?`.

List a function there only when CI has a real reason to change its configuration, for example because it attaches a layer and must be repointed when a new layer version is published, and only when its environment holds nothing secret (table names, ARNs, URLs). For those functions a stale CI variable produces a wrong value that fails loudly, not a blanked credential.

For every other function, a plan that tries to change configuration fails with `AccessDenied`. That denial is the safety mechanism. In the pipeline this was extracted from, it is what stopped a CI run whose secret variables had drifted stale from overwriting live environment variables.

When a deploy fails with `AccessDenied` on `UpdateFunctionConfiguration` for a function that is not listed, do not widen the list first. Compare the variables the CI run passed against the live configuration, confirm what the plan would change, and check whether that function's environment holds a secret. If it does, the answer is to fix the CI variables or apply by hand, not to add the function.

A related rule for the workflow: every Terraform variable that feeds a function's environment must be passed in CI with its live value, including non-secret ones. A variable left to its default plans a change back to that default.

### 3. terraform apply needs more than ReadOnlyAccess

Failure: the role has `ReadOnlyAccess` plus the Lambda permissions. `terraform plan` works. `terraform apply` then fails in one of two places.

- State. Apply writes the state object and, with the S3 backend's `use_lockfile = true`, creates and later deletes a `<key>.tflock` object next to it. That needs `s3:PutObject`, `s3:GetObject` and `s3:DeleteObject`. The module grants them on `state_key_prefix` only, so a bucket that holds state for several stacks does not expose the others to this role.
- Layers. Replacing a layer publishes the new version and deletes the old one. Without `lambda:DeleteLayerVersion` the apply fails after the new version already exists.

A point that makes missing permissions worse than they look: the apply that would create the resource CI is not allowed to create is the same apply that ships the code. One denied action aborts the run, and the code deploy goes with it. If your stack manages resources beyond what this module models (alarms, metric filters, a published object), grant exactly those through `extra_policy_json`, scoped by name.

`ReadOnlyAccess` itself is there because plan refreshes every resource in state and must be able to read every resource type the stack manages. Set `attach_readonly_access = false` if you would sooner maintain a narrower read policy yourself.

### 4. Every account Terraform touches needs a credential

Failure: the stack deploys to one account but also manages a few resources in a second account through a provider alias. CI is given a role in the first account only. Every run fails during refresh, before anything is deployed, even though the run never intended to change anything in the second account.

Terraform refreshes all resources in state on every plan and apply, in every account. `modules/readonly-role` creates the credential for those accounts: same pinned trust, `ReadOnlyAccess`, and nothing else unless you add explicit read actions. If a change to the secondary account is ever planned, it fails in CI with `AccessDenied` and has to be applied by a person with an admin profile. That is intended.

### 5. Two accounts in one job: ambient credentials override AWS_PROFILE

Failure: the workflow calls `aws-actions/configure-aws-credentials` once per account, then runs commands with `AWS_PROFILE=primary`. Every command runs as the last account configured, whatever profile it asks for. If the last account is the read-only one, writes fail with confusing `AccessDenied` errors. If it is not, commands run against the wrong account.

The cause: the action exports the session as `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` and `AWS_SESSION_TOKEN` for every later step in the job. The AWS credential chain checks those environment variables before it considers `AWS_PROFILE`. Each call to the action also overwrites the previous session.

The fix, shown in `examples/workflows/deploy.yml`:

1. After each `configure-aws-credentials` call, append the session to `~/.aws/credentials` under a named profile, before the next call overwrites it.
2. After the last one, blank the three variables through `$GITHUB_ENV`:

   ```yaml
   - name: Clear the ambient AWS credential env vars
     run: |
       echo "AWS_ACCESS_KEY_ID=" >> "$GITHUB_ENV"
       echo "AWS_SECRET_ACCESS_KEY=" >> "$GITHUB_ENV"
       echo "AWS_SESSION_TOKEN=" >> "$GITHUB_ENV"
   ```

3. From then on, select credentials with `AWS_PROFILE` or provider `profile` arguments.

The example workflow also adds a step that calls `sts get-caller-identity` under each profile and compares the account ID, so a mistake here fails the run early.

The session credentials are short-lived and the runner's home directory is discarded with a GitHub-hosted runner. On self-hosted runners, delete `~/.aws/credentials` at the end of the job.

### 6. A role cannot widen itself

Failure: a pull request adds a new resource and, in the same change, the IAM permission the deploy role needs to create it. CI applies the change with the old permissions, is denied, and the whole apply aborts, including the code deploy.

The deploy role has no IAM write access. That is deliberate: a CI role that can edit its own policy has whatever permissions it likes. The cost is an ordering rule:

1. A change to either role is applied by a person with admin credentials, first.
2. The change that depends on the new permission is merged and deployed after that.

Keeping the role definitions in their own root configuration with their own state, as in `examples/two-account`, makes this natural. If you keep them in the same stack that CI applies, a person must run a targeted apply of the role resources before merging, and that is a step that will eventually be forgotten.

## What is and is not tested

Checked locally before each commit, and by `.github/workflows/ci.yml`, with no AWS credentials:

- `terraform fmt -check -recursive`.
- `terraform validate` on both modules and the example, against the real AWS provider schema.
- `terraform test` with `mock_provider "aws"` (see `tests/`). The tests assert that the trust policy contains the exact subject strings for the given repository, refs and environments, uses `StringEquals` only, and pins `aud`. They assert that wildcards are rejected in refs, in the repository name, and in `lambda_config_function_arns`. They assert that statements are omitted when their inputs are empty, that `UpdateFunctionConfiguration` appears only on the enumerated ARNs, that the generated policy grants no IAM actions, and that the read-only role has no inline policy by default and rejects write actions and wildcards in `extra_read_actions`.
- `terraform validate` was also run once by hand with the AWS provider pinned to exactly 6.0.0, the minimum the modules allow, to confirm that omitting `thumbprint_list` on the OIDC provider is accepted there.

Not tested:

- This repository's generalized modules have not been applied to a live AWS account. The pipeline they were extracted from runs in production, but the code here was restructured into variables and modules after extraction, and that form has only been validated and unit-tested against a mock provider. A mock provider checks the logic of the configuration. It does not check that IAM accepts the policies or that they grant what a real deploy needs.
- The example workflow has not been run. It follows the structure of the production workflow, with placeholders. The `sts get-caller-identity` check step and the build step were written for this example.
- That IAM accepts a GitHub OIDC provider created without thumbprints. The provider schema allows it, which is all `terraform validate` proves. It has not been confirmed by a live apply from this repository. The production pipeline sets thumbprints explicitly.
- The CI workflow in this repository has not yet run on GitHub. The same commands pass locally with Terraform 1.15.3.
- AWS partitions other than `aws` are handled by a partition lookup but have not been exercised.
- `ReadOnlyAccess` coverage of your stack. If plan fails on a read action, add it through `extra_policy_json` or `extra_read_actions`.

Apply to a non-production account first, and run a deploy end to end before you rely on it.

## Running the checks locally

```sh
terraform fmt -check -recursive
for dir in modules/deploy-role modules/readonly-role examples/two-account; do
  terraform -chdir="$dir" init -backend=false
  terraform -chdir="$dir" validate
done
terraform init -backend=false
terraform test
```

## License

MIT. See [LICENSE](LICENSE).
