# OpenStack on AWS

Deploy Canonical OpenStack (Sunbeam) into your own AWS account through a GitHub
Actions pipeline. Fork this repo, provision one IAM role with Terraform locally,
add a few repo secrets, then run the workflow — it builds the EC2 infrastructure
and installs OpenStack end to end. No AWS keys are stored in GitHub; the pipeline
uses short-lived OIDC credentials.

## How it works

| Component | Run by | Purpose |
|---|---|---|
| `infra/aws-github-actions` | You, locally, once | Creates the GitHub OIDC IAM role + remote Terraform state (S3 + DynamoDB). |
| `infra/aws` | The pipeline | Creates the VPC / EC2 / EBS infrastructure. |
| `.github/workflows/deploy-aws-openstack.yml` | GitHub Actions | Assumes the role, applies `infra/aws`, installs OpenStack. |

## Prerequisites

- An AWS account, with local AWS CLI credentials that can create IAM / S3 / DynamoDB.
- `terraform`, `aws`, and `gh` CLIs installed.

## 1. Fork this repo

Fork it into your own account, then **enable Actions on the fork** (forks ship with
workflows disabled): open the fork's **Actions** tab → **I understand my workflows,
enable them**.

## 2. Clone your fork and create an SSH key

```bash
git clone https://github.com/<your-account>/openstack-aws-deployment.git
cd openstack-aws-deployment
ssh-keygen -t ed25519 -N '' -f ~/.ssh/openstack-aws-github-actions
```

The pipeline uses this key to reach the EC2 nodes. Do not commit it.

## 3. Configure the bootstrap Terraform

```bash
cp infra/aws-github-actions/terraform.tfvars.example infra/aws-github-actions/terraform.tfvars
```

Edit it for your account and fork:

```hcl
aws_region        = "eu-west-2"
aws_profile       = "<your-aws-profile>"
target_account_id = "<your-aws-account-id>"

github_owner = "<your-account>"
github_repo  = "openstack-aws-deployment"
allowed_refs = ["refs/heads/main"]

create_github_oidc_provider = true
```

If your account already has a GitHub OIDC provider, set
`create_github_oidc_provider = false` and `existing_github_oidc_provider_arn = "..."`.

## 4. Provision the role locally

```bash
make aws-role-init
make aws-role-plan
make aws-role-apply
make aws-role-output
```

This creates the IAM role the pipeline assumes plus the remote state backend, and
prints the values used in the next step.

## 5. Add the repo variables and secrets

In your fork: **Settings → Secrets and variables → Actions**, or with `gh` from the
fork clone:

```bash
gh variable set AWS_REGION         --body "$(terraform -chdir=infra/aws-github-actions output -raw aws_region)"
gh variable set AWS_ROLE_ARN       --body "$(terraform -chdir=infra/aws-github-actions output -raw github_actions_role_arn)"
gh variable set TF_STATE_BUCKET    --body "$(terraform -chdir=infra/aws-github-actions output -raw terraform_state_bucket)"
gh variable set TF_LOCK_TABLE      --body "$(terraform -chdir=infra/aws-github-actions output -raw terraform_lock_table)"
gh variable set TF_STATE_KEY       --body "$(terraform -chdir=infra/aws-github-actions output -raw terraform_state_key)"
gh variable set AWS_SSH_PUBLIC_KEY --body "$(cat ~/.ssh/openstack-aws-github-actions.pub)"

gh secret set AWS_SSH_PRIVATE_KEY < ~/.ssh/openstack-aws-github-actions
gh secret set OPENSTACK_DEMO_PASSWORD      # prompts for a password
```

| Variable | Source |
|---|---|
| `AWS_REGION`, `AWS_ROLE_ARN`, `TF_STATE_BUCKET`, `TF_LOCK_TABLE`, `TF_STATE_KEY` | Terraform outputs (step 4) |
| `AWS_SSH_PUBLIC_KEY` | `~/.ssh/openstack-aws-github-actions.pub` |

| Secret | Value |
|---|---|
| `AWS_SSH_PRIVATE_KEY` | `~/.ssh/openstack-aws-github-actions` |
| `OPENSTACK_DEMO_PASSWORD` | a password for the demo OpenStack user |

Optional variables: `ADDITIONAL_ADMIN_CIDR_BLOCKS_JSON`,
`ALLOCATE_EIPS_FOR_OPENSTACK_FIPS`, `ALLOCATE_EIPS_FOR_METALLB_VIPS`.

## 6. Run the pipeline

In your fork: **Actions → Deploy AWS OpenStack → Run workflow**:

- `action` = `deploy`
- `run_openstack` = `true`
- `topology` = `ha` (3 control + 3 workers) or `minimal` (1+1, cheapest eval, not HA)
- `admin_cidr` = your public IP/CIDR for SSH + API + dashboard (optional)

A full run takes well over an hour.

## 7. Get access

When the run finishes it uploads an **`admin-openrc`** artifact (contains
`OS_PASSWORD`) and prints the Horizon dashboard URL + login fields in the log. The
dashboard sits on a private VIP — set `ALLOCATE_EIPS_FOR_METALLB_VIPS=true` for a
public IP, or reach it over a VPN / SSH tunnel into the VPC.

## Tear down

- Infrastructure: run the workflow again with `action = destroy`.
- The IAM role + state backend: `terraform -chdir=infra/aws-github-actions destroy`.

---

> This repo also contains on-prem (bare-metal) deployment code, unused for the AWS
> path above. For a deeper walkthrough of the pipeline see
> `docs/04-github-actions-aws-setup.md`.
