output "aws_account_id" {
  description = "AWS account where the bootstrap resources were created."
  value       = data.aws_caller_identity.current.account_id
}

output "aws_region" {
  description = "AWS region used by the bootstrap stack."
  value       = var.aws_region
}

output "github_actions_role_arn" {
  description = "IAM role ARN for the GitHub Actions workflow."
  value       = aws_iam_role.github_actions.arn
}

output "github_oidc_provider_arn" {
  description = "GitHub OIDC provider ARN used by the role trust policy."
  value       = local.github_oidc_provider_arn
}

output "terraform_state_bucket" {
  description = "S3 bucket for the AWS infra Terraform backend."
  value       = aws_s3_bucket.terraform_state.bucket
}

output "terraform_lock_table" {
  description = "DynamoDB table for Terraform state locking."
  value       = aws_dynamodb_table.terraform_locks.name
}

output "terraform_state_key" {
  description = "S3 key for the AWS infra Terraform state."
  value       = var.state_key
}

output "github_actions_required_vars" {
  description = "Repository variables to set for the workflow."
  value = {
    AWS_REGION      = var.aws_region
    AWS_ROLE_ARN    = aws_iam_role.github_actions.arn
    TF_STATE_BUCKET = aws_s3_bucket.terraform_state.bucket
    TF_LOCK_TABLE   = aws_dynamodb_table.terraform_locks.name
    TF_STATE_KEY    = var.state_key
  }
}
