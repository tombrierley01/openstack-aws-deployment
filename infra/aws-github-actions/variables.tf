variable "aws_region" {
  description = "AWS region for the bootstrap resources and default GitHub Actions deployment."
  type        = string
  default     = "eu-west-2"
}

variable "aws_profile" {
  description = "Optional local AWS CLI profile used for the one-time bootstrap apply."
  type        = string
  default     = null
}

variable "target_account_id" {
  description = "Optional guardrail. If set, Terraform fails unless local AWS credentials are for this account."
  type        = string
  default     = null
}

variable "project_name" {
  description = "Name prefix for bootstrap resources."
  type        = string
  default     = "onprem-cloud"
}

variable "github_owner" {
  description = "GitHub repository owner or organization allowed to assume the role."
  type        = string
}

variable "github_repo" {
  description = "GitHub repository name allowed to assume the role."
  type        = string
}

variable "allowed_refs" {
  description = "Git refs allowed to assume the role through GitHub OIDC."
  type        = list(string)
}

variable "role_name" {
  description = "IAM role name assumed by GitHub Actions."
  type        = string
  default     = "openstack-github-actions-admin"
}

variable "role_policy_arns" {
  description = "Managed policies attached to the GitHub Actions role. AdministratorAccess matches the requested bootstrap model."
  type        = list(string)
  default     = ["arn:aws:iam::aws:policy/AdministratorAccess"]
}

variable "create_github_oidc_provider" {
  description = "Create the token.actions.githubusercontent.com OIDC provider. Set false and provide existing_github_oidc_provider_arn if the account already has one."
  type        = bool
  default     = true
}

variable "existing_github_oidc_provider_arn" {
  description = "Existing GitHub OIDC provider ARN to use when create_github_oidc_provider is false."
  type        = string
  default     = null
}

variable "state_bucket_name" {
  description = "Optional S3 bucket name for the AWS infra Terraform backend. Defaults to a deterministic account/region-scoped name."
  type        = string
  default     = null
}

variable "lock_table_name" {
  description = "Optional DynamoDB lock table name for the AWS infra Terraform backend."
  type        = string
  default     = null
}

variable "state_key" {
  description = "S3 object key used by the AWS infra Terraform backend."
  type        = string
  default     = "onprem-cloud/aws/terraform.tfstate"
}

variable "tags" {
  description = "Additional tags for bootstrap resources."
  type        = map(string)
  default     = {}
}
