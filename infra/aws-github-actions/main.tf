data "aws_caller_identity" "current" {}

locals {
  sanitized_project_name = lower(replace(var.project_name, "_", "-"))
  state_bucket_name      = coalesce(var.state_bucket_name, "${local.sanitized_project_name}-${data.aws_caller_identity.current.account_id}-${var.aws_region}-tfstate")
  lock_table_name        = coalesce(var.lock_table_name, "${local.sanitized_project_name}-${data.aws_caller_identity.current.account_id}-${var.aws_region}-tf-locks")

  github_oidc_url          = "https://token.actions.githubusercontent.com"
  github_oidc_provider_arn = var.create_github_oidc_provider ? aws_iam_openid_connect_provider.github[0].arn : coalesce(var.existing_github_oidc_provider_arn, "MISSING_GITHUB_OIDC_PROVIDER_ARN")
  github_subjects = [
    for ref in var.allowed_refs :
    "repo:${var.github_owner}/${var.github_repo}:ref:${ref}"
  ]
}

check "target_account" {
  assert {
    condition     = var.target_account_id == null || data.aws_caller_identity.current.account_id == var.target_account_id
    error_message = "Local AWS credentials are for account ${data.aws_caller_identity.current.account_id}, not target_account_id ${var.target_account_id}."
  }
}

resource "aws_iam_openid_connect_provider" "github" {
  count = var.create_github_oidc_provider ? 1 : 0

  url            = local.github_oidc_url
  client_id_list = ["sts.amazonaws.com"]

  tags = {
    Name = "github-actions"
  }
}

resource "aws_iam_role" "github_actions" {
  name                 = var.role_name
  max_session_duration = 14400

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Federated = local.github_oidc_provider_arn
        }
        Action = "sts:AssumeRoleWithWebIdentity"
        Condition = {
          StringEquals = {
            "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
          }
          StringLike = {
            "token.actions.githubusercontent.com:sub" = local.github_subjects
          }
        }
      }
    ]
  })

  lifecycle {
    precondition {
      condition     = var.create_github_oidc_provider || var.existing_github_oidc_provider_arn != null
      error_message = "Set existing_github_oidc_provider_arn when create_github_oidc_provider is false."
    }
  }

  tags = {
    Name = var.role_name
  }
}

resource "aws_iam_role_policy_attachment" "github_actions" {
  for_each = toset(var.role_policy_arns)

  role       = aws_iam_role.github_actions.name
  policy_arn = each.key
}

resource "aws_s3_bucket" "terraform_state" {
  bucket = local.state_bucket_name

  tags = {
    Name = local.state_bucket_name
    Role = "terraform-state"
  }
}

resource "aws_s3_bucket_versioning" "terraform_state" {
  bucket = aws_s3_bucket.terraform_state.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "terraform_state" {
  bucket = aws_s3_bucket.terraform_state.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "terraform_state" {
  bucket = aws_s3_bucket.terraform_state.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_dynamodb_table" "terraform_locks" {
  name         = local.lock_table_name
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "LockID"

  attribute {
    name = "LockID"
    type = "S"
  }

  tags = {
    Name = local.lock_table_name
    Role = "terraform-locks"
  }
}
