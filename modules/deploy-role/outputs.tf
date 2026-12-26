output "role_arn" {
  description = "ARN of the deploy role. Use it as role-to-assume in aws-actions/configure-aws-credentials."
  value       = aws_iam_role.this.arn
}

output "role_name" {
  description = "Name of the deploy role."
  value       = aws_iam_role.this.name
}

output "oidc_provider_arn" {
  description = "ARN of the GitHub OIDC provider the role trusts, whether created here or passed in. Pass it to other roles in the same account."
  value       = local.oidc_provider_arn
}

output "allowed_subjects" {
  description = "The exact OIDC subject strings the trust policy accepts."
  value       = local.allowed_subjects
}

output "policy_statement_sids" {
  description = "Sids of the statements present in the module's inline deploy policy. Empty when no write inputs were given."
  value       = [for s in local.statements : s.Sid]
}
