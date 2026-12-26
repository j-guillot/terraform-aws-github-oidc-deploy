output "role_arn" {
  description = "ARN of the read-only role. Use it as role-to-assume for the secondary account's configure-aws-credentials step."
  value       = aws_iam_role.this.arn
}

output "role_name" {
  description = "Name of the read-only role."
  value       = aws_iam_role.this.name
}

output "oidc_provider_arn" {
  description = "ARN of the GitHub OIDC provider the role trusts, whether created here or passed in."
  value       = local.oidc_provider_arn
}

output "allowed_subjects" {
  description = "The exact OIDC subject strings the trust policy accepts."
  value       = local.allowed_subjects
}
