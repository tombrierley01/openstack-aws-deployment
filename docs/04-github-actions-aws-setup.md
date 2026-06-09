# Doc 04 - GitHub Actions AWS setup

This guide sets up the fully automated AWS path:

1. You run one local Terraform stack with AWS credentials that can create IAM,
   S3 and DynamoDB resources.
2. That stack creates the IAM role GitHub Actions will assume, plus remote
   Terraform state storage.
3. You copy the bootstrap outputs into GitHub repository variables/secrets.
4. You run the GitHub Actions workflow.
5. The workflow creates the AWS EC2 infrastructure and then runs the OpenStack
   deployment on those instances.

No AWS access keys are stored in GitHub. GitHub Actions uses OIDC to request
short-lived AWS credentials for the IAM role created by the local bootstrap.

## Architecture

There are two Terraform stacks:

| Stack | Run by | Purpose |
| --- | --- | --- |
| `infra/aws-github-actions` | You, locally, once | Creates the GitHub OIDC role and remote state backend. |
| `infra/aws` | GitHub Actions | Creates EC2/VPC/EBS infrastructure and generated Ansible files. |

There is one GitHub Actions workflow:

| Workflow | File | Purpose |
| --- | --- | --- |
| `Deploy AWS OpenStack` | `.github/workflows/deploy-aws-openstack.yml` | Assumes the AWS role, applies `infra/aws`, then runs Ansible/Sunbeam. |

The bootstrap Terraform plan creates:

- GitHub OIDC provider, unless the account already has one.
- IAM role for GitHub Actions.
- `AdministratorAccess` policy attachment for that role.
- S3 bucket for `infra/aws` Terraform state.
- S3 bucket versioning, encryption and public-access-block settings.
- DynamoDB table for Terraform state locks.

## 1. Prerequisites

Install or verify these locally:

```bash
terraform version
aws --version
gh --version        # optional, only needed for CLI-based GitHub variable setup
```

Authenticate to the AWS account where you want to deploy OpenStack. Use whatever
profile name your AWS CLI is configured with:

```bash
aws sso login --profile <aws-profile>
AWS_PROFILE=<aws-profile> aws sts get-caller-identity
```

Record the returned AWS account ID. You will use it as `target_account_id` so
Terraform fails fast if you are accidentally authenticated to the wrong account.

## 2. Create The Pipeline SSH Key

The pipeline needs an SSH key so Ansible can connect to the EC2 nodes after
Terraform creates them. Create a dedicated key:

```bash
ssh-keygen -t ed25519 -N '' -f ~/.ssh/openstack-aws-github-actions
```

This creates:

- `~/.ssh/openstack-aws-github-actions`
- `~/.ssh/openstack-aws-github-actions.pub`

Do not commit either file. The private key becomes a GitHub secret, and the
public key becomes a GitHub repository variable.

## 3. Configure The Local Bootstrap Terraform

Copy the example tfvars:

```bash
cp infra/aws-github-actions/terraform.tfvars.example infra/aws-github-actions/terraform.tfvars
```

Set it for your AWS account and GitHub repository:

```hcl
aws_region        = "<aws-region>"
aws_profile       = "<aws-profile>"
target_account_id = "<aws-account-id>"

github_owner = "<github-owner-or-org>"
github_repo  = "<github-repository-name>"
allowed_refs = ["refs/heads/<branch-name>"]

role_name        = "openstack-github-actions-admin"
role_policy_arns = ["arn:aws:iam::aws:policy/AdministratorAccess"]

create_github_oidc_provider = true
```

Example `allowed_refs` values:

```hcl
allowed_refs = ["refs/heads/main"]
allowed_refs = ["refs/heads/aws"]
allowed_refs = ["refs/heads/feature/aws-openstack"]
```

Use the exact branch ref that will run `.github/workflows/deploy-aws-openstack.yml`.

If the AWS account already has a GitHub OIDC provider, change the final block:

```hcl
create_github_oidc_provider       = false
existing_github_oidc_provider_arn = "arn:aws:iam::<aws-account-id>:oidc-provider/token.actions.githubusercontent.com"
```

## 4. Provision The GitHub Actions Role Locally

Initialize, validate and plan:

```bash
make aws-role-init
terraform -chdir=infra/aws-github-actions validate
make aws-role-plan
```

Review the plan. It should create only the bootstrap resources listed above.

Apply the bootstrap:

```bash
make aws-role-apply
```

This is the only step that requires broad local AWS permissions. After this,
GitHub Actions can deploy the rest by assuming the new role.

Print the outputs:

```bash
make aws-role-output
```

You will use these outputs in GitHub.

## 5. Configure GitHub Repository Variables And Secrets

Open:

```text
GitHub repo -> Settings -> Secrets and variables -> Actions
```

Create these repository variables:

| Variable | Value |
| --- | --- |
| `AWS_REGION` | `aws_region` output |
| `AWS_ROLE_ARN` | `github_actions_role_arn` output |
| `TF_STATE_BUCKET` | `terraform_state_bucket` output |
| `TF_LOCK_TABLE` | `terraform_lock_table` output |
| `TF_STATE_KEY` | `terraform_state_key` output |
| `AWS_SSH_PUBLIC_KEY` | Contents of `~/.ssh/openstack-aws-github-actions.pub` |

Create these repository secrets:

| Secret | Value |
| --- | --- |
| `AWS_SSH_PRIVATE_KEY` | Contents of `~/.ssh/openstack-aws-github-actions` |
| `OPENSTACK_DEMO_PASSWORD` | Password for the Sunbeam demo OpenStack user |

Optional repository variables:

| Variable | Value |
| --- | --- |
| `ADDITIONAL_ADMIN_CIDR_BLOCKS_JSON` | JSON list of extra CIDRs allowed to SSH/API/FIP ports, for example `["203.0.113.10/32"]`. |
| `ALLOCATE_EIPS_FOR_OPENSTACK_FIPS` | `true` to map AWS Elastic IPs to nested OpenStack floating IPs. |
| `ALLOCATE_EIPS_FOR_METALLB_VIPS` | `true` to map AWS Elastic IPs to OpenStack API VIPs. |

With the GitHub CLI, after `make aws-role-apply`, you can set the core values:

```bash
gh variable set AWS_REGION --body "$(terraform -chdir=infra/aws-github-actions output -raw aws_region)"
gh variable set AWS_ROLE_ARN --body "$(terraform -chdir=infra/aws-github-actions output -raw github_actions_role_arn)"
gh variable set TF_STATE_BUCKET --body "$(terraform -chdir=infra/aws-github-actions output -raw terraform_state_bucket)"
gh variable set TF_LOCK_TABLE --body "$(terraform -chdir=infra/aws-github-actions output -raw terraform_lock_table)"
gh variable set TF_STATE_KEY --body "$(terraform -chdir=infra/aws-github-actions output -raw terraform_state_key)"
gh variable set AWS_SSH_PUBLIC_KEY --body "$(cat ~/.ssh/openstack-aws-github-actions.pub)"

gh secret set AWS_SSH_PRIVATE_KEY < ~/.ssh/openstack-aws-github-actions
gh secret set OPENSTACK_DEMO_PASSWORD
```

## 6. Run The Pipeline

Push the branch that you listed in `allowed_refs`:

```bash
git push origin <branch-name>
```

In GitHub Actions, run:

```text
Deploy AWS OpenStack
```

Use:

```text
action = deploy
run_openstack = true
topology = ha                  # 'ha' (3+3) or 'minimal' (1+1, eval)
admin_cidr = 203.0.113.10      # optional: your public IP/CIDR to whitelist
```

`topology` chooses the cluster size:

| Value     | Control | Workers | Use it for                                                        |
|-----------|---------|---------|-------------------------------------------------------------------|
| `ha`      | 3       | 3       | Production-shaped: HA control plane + 3-replica MicroCeph.        |
| `minimal` | 1       | 1       | Cheapest evaluation. **Not HA**; single OSD → single-replica Ceph.|

`minimal` is the quickest/cheapest way to try the stack end to end; `ha` is the
resilient layout. (For other combinations, run local Terraform and set
`control_count` / `compute_count` directly — see [Doc 03](03-aws-ec2.md).)

`admin_cidr` is your public IP (or CIDR) to whitelist for SSH, the OpenStack API
and the Horizon dashboard. A bare IP is treated as `/32`. The CI runner's own IP
is always allowed; your value is added on top (merged with the
`ADDITIONAL_ADMIN_CIDR_BLOCKS_JSON` repo variable if set). Leave it blank to allow
only the runner.

> The Horizon dashboard listens on a **private** MetalLB VIP. Whitelisting your IP
> grants access only if that VIP is reachable from it: set the
> `ALLOCATE_EIPS_FOR_METALLB_VIPS` repo variable to `true` for a public Elastic IP,
> or reach it over a VPN / SSH tunnel into the VPC.

The workflow is manually triggered with `workflow_dispatch`. It is defined in:

```text
.github/workflows/deploy-aws-openstack.yml
```

## 7. What The Pipeline Does

The `Deploy AWS OpenStack` workflow does this:

1. Checks out the repo.
2. Verifies all required GitHub variables/secrets exist.
3. Uses GitHub OIDC to assume `AWS_ROLE_ARN`.
4. Installs Terraform.
5. Installs Ansible.
6. Writes the SSH private key from `AWS_SSH_PRIVATE_KEY`.
7. Detects the current GitHub runner public IP.
8. Passes that runner IP as `TF_VAR_admin_cidr_blocks`, and merges your
   `admin_cidr` input (plus any `ADDITIONAL_ADMIN_CIDR_BLOCKS_JSON`) into
   `TF_VAR_additional_admin_cidr_blocks`, so the EC2 security group allows SSH +
   API + dashboard from the runner and your IP.
9. Writes `infra/aws/backend.hcl` from `TF_STATE_BUCKET`, `TF_LOCK_TABLE`,
   `TF_STATE_KEY` and `AWS_REGION`.
10. Runs `terraform -chdir=infra/aws init -backend-config=backend.hcl`.
11. Runs `terraform -chdir=infra/aws apply -auto-approve`.
12. Terraform creates:
    - VPC and public route table.
    - Management subnet and provider subnet.
    - Three Ubuntu 24.04 control nodes (HA; `control_count`, default 3).
    - Three Ubuntu 24.04 compute/storage nodes.
    - Nested virtualization enabled on EC2.
    - Provider ENI on the primary control node.
    - Secondary private IPs for MetalLB API VIPs.
    - Secondary private IPs for OpenStack floating IPs.
    - Dedicated EBS volumes for MicroCeph OSDs.
    - `inventory/aws-hosts.yml`.
    - `inventory/aws-vars.yml`.
13. Installs Ansible collections with `make deps`.
14. Waits until `make aws-ping` can SSH to all EC2 nodes.
15. Runs `make aws-deploy`, which executes:
    - `playbooks/00-preflight.yml`
    - `playbooks/10-prepare-nodes.yml`
    - `playbooks/20-bootstrap-primary.yml`
    - `playbooks/25-join-control.yml`
    - `playbooks/30-configure-cloud.yml`
    - `playbooks/40-join-workers.yml`
    - `playbooks/50-verify.yml`
16. Fetches `admin-openrc` and uploads it as the **`admin-openrc`** workflow
    artifact (download it from the run to get the admin password).
17. Prints the Horizon dashboard URL and the login fields — **User Name** (`admin`)
    and **Domain** — and points to the artifact for the **Password** (`OS_PASSWORD`,
    kept out of the build log).

Expect the full OpenStack run to take a long time. Sunbeam bootstrap and worker
joins commonly take well over an hour together.

## 8. Running Only The AWS Infra

To create the EC2 infrastructure but skip OpenStack installation:

```text
action = deploy
run_openstack = false
```

This is useful for testing the Terraform/EC2 layer before running Sunbeam.

## 9. Destroy AWS Infra

To destroy the EC2/OpenStack AWS infrastructure through GitHub:

```text
Workflow: Deploy AWS OpenStack
action = destroy
```

This runs:

```bash
terraform -chdir=infra/aws destroy -auto-approve
```

It deletes the VPC, EC2 nodes, EBS volumes, Elastic IP mappings if enabled, and
other AWS resources managed by `infra/aws`.

It does not delete the local-bootstrap resources. The GitHub role and remote
state bucket are separate by design.

## 10. Destroy The Bootstrap Role

Only do this when you no longer want GitHub Actions connected to the AWS account:

```bash
terraform -chdir=infra/aws-github-actions destroy \
  -var='aws_profile=<aws-profile>' \
  -var='target_account_id=<aws-account-id>'
```

If the S3 state bucket contains Terraform state versions, AWS may prevent bucket
deletion until the objects are removed.

## 11. Security Notes

This setup intentionally attaches `AdministratorAccess` to the GitHub Actions
role because this lab stack needs to manage VPC, EC2, EBS, IAM-adjacent
resources, S3 backend resources and optional Elastic IPs.

The trust policy is constrained to:

- the `github_owner` and `github_repo` you set
- the branch refs in `allowed_refs`
- OIDC audience `sts.amazonaws.com`

Once the AWS resource set is stable, replace `AdministratorAccess` with a
narrower managed policy.

## 12. Troubleshooting

If the workflow cannot assume the role:

- Check `AWS_ROLE_ARN` is exactly the `github_actions_role_arn` output.
- Check the workflow is running from a branch included in `allowed_refs`.
- Check `github_owner` and `github_repo` match the repository running the workflow.

If Ansible cannot SSH:

- Check `AWS_SSH_PRIVATE_KEY` matches `AWS_SSH_PUBLIC_KEY`.
- Check the workflow reached the Terraform apply step.
- Check the EC2 nodes have public IPs in the Terraform output.
- Re-run the workflow; the runner IP changes every run and is passed into
  `admin_cidr_blocks`.

If local Terraform tries the wrong AWS account:

- Run `AWS_PROFILE=<aws-profile> aws sts get-caller-identity`.
- Keep `target_account_id = "<aws-account-id>"` in bootstrap tfvars.
