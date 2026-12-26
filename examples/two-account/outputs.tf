output "deploy_role_arn" {
  description = "role-to-assume for the primary account step of the workflow."
  value       = module.deploy_role.role_arn
}

output "secondary_readonly_role_arn" {
  description = "role-to-assume for the secondary account step of the workflow."
  value       = module.secondary_readonly.role_arn
}

output "allowed_subjects" {
  description = "OIDC subjects accepted by both roles."
  value       = module.deploy_role.allowed_subjects
}
