# Doc 03 - AWS EC2 deployment

This branch can build the six "OpenStack-ready" machines in AWS (an HA control
plane: 3 control + 3 compute/storage) before running the existing Canonical
OpenStack/Sunbeam Ansible flow. Set `control_count = 1` for a non-HA single
control node.

For the GitHub Actions automation path, use
[Doc 04 - GitHub Actions AWS setup](04-github-actions-aws-setup.md) first. This
document covers the AWS EC2 stack that both local Terraform and the pipeline
deploy.

Terraform owns the EC2 prerequisite layer:

- VPC, public route table and two subnets.
- Three control nodes and three compute/storage workers on Ubuntu 24.04
  (set `control_count` to change the control-plane size; default 3).
- EC2 nested virtualization enabled for KVM/Nova.
- A management ENI on every node.
- A provider ENI on the **primary** control node for OpenStack external/floating traffic.
- Secondary private IPs reserved for MetalLB API VIPs and OpenStack floating IPs
  (anchored to the primary control node).
- Blank EBS data volumes attached to workers for MicroCeph OSDs.
- Generated Ansible inventory and AWS-specific variables.

Ansible still owns the OpenStack deployment:

- preflight checks
- node preparation
- Sunbeam control-plane bootstrap (primary)
- Sunbeam control-node joins + cluster resize (HA)
- Sunbeam configure
- worker joins
- verification

## 1. AWS constraints

Nested OpenStack instances need KVM on the EC2 host. AWS currently supports
nested virtualization on virtual `C8i`, `M8i`, and `R8i` instance families, and
the Terraform defaults use `m8i.xlarge` for the control node and `m8i.2xlarge`
for workers.

If you switch to bare-metal EC2 instance types, set
`enable_nested_virtualization = false` because bare metal exposes the hardware
directly and does not use the EC2 nested virtualization CPU option.

Keep the default `compute_count = 3` for an HA MicroCeph set (three storage
workers). The only other supported value is `compute_count = 1` for a minimal/eval
deployment: a single OSD, which the join playbook reconfigures to single-replica
Ceph (not redundant). The GitHub Actions pipeline exposes these two shapes as the
`topology` input (`ha` = 3+3, `minimal` = 1+1).

`control_count` defaults to `3` for an HA control plane. Use `1` for a single
(non-HA) control node; values must be `1` or an odd number ≥ 3 so the K8s/dqlite
and Juju controller keep quorum. Only the primary control node carries the API
VIPs and provider ENI — see the networking note in section 6.

## 2. Local prerequisites

On the machine where you run this repo:

```bash
terraform version
aws sts get-caller-identity
make deps
```

You need AWS credentials with enough permission to create EC2 instances, VPC
networking, security groups, EBS volumes, key pairs, network interfaces and,
if enabled, Elastic IPs.

If your AWS account uses SSO, authenticate before planning or applying:

```bash
aws sso login --profile <profile>
```

Then set the same profile in `infra/aws/terraform.tfvars`:

```hcl
aws_profile = "<profile>"
```

## 3. Configure Terraform

Copy the example tfvars file and edit it:

```bash
cp infra/aws/terraform.tfvars.example infra/aws/terraform.tfvars
```

At minimum set:

```hcl
admin_cidr_blocks = ["YOUR_PUBLIC_IP/32"]

# Either use an existing EC2 key pair:
key_name = "my-existing-key"

# Or leave key_name null and import your local public key:
key_name             = null
ssh_public_key_path  = "~/.ssh/id_ed25519.pub"
ssh_private_key_path = "~/.ssh/id_ed25519"
```

Optional settings worth checking:

```hcl
aws_region            = "eu-west-2"
control_instance_type = "m8i.xlarge"
compute_instance_type = "m8i.2xlarge"
ceph_volume_size_gb   = 250

# Creates billable public IPv4 addresses for nested OpenStack floating IPs.
allocate_eips_for_openstack_fips = false
allocate_eips_for_metallb_vips   = false
```

The generated files are:

- `inventory/aws-hosts.yml`
- `inventory/aws-vars.yml`

They are ignored by git because they are environment-specific and
`aws-vars.yml` can contain the demo OpenStack password.

## 4. Provision the EC2 prerequisite layer

```bash
make aws-init
make aws-plan
make aws-apply
make aws-output
```

After `aws-apply`, Terraform has created the EC2 nodes and generated the
Ansible inventory/vars files.

Check SSH and hardware readiness:

```bash
make aws-ping
make aws-preflight
```

## 5. Deploy OpenStack

Run the same Sunbeam sequence against the generated AWS inventory:

```bash
make aws-deploy
```

Or run stages one at a time:

```bash
make aws-prepare
make aws-bootstrap
make aws-join-control   # join extra control nodes for HA + resize (no-op if control_count=1)
make aws-configure
make aws-join
make aws-verify
```

Fetch credentials and inspect Horizon:

```bash
make aws-openrc
make aws-dashboard
```

The AWS OpenRC file is written to `./admin-openrc.aws`.

`make aws-dashboard` runs through SSH and can print the dashboard URL even when
the API VIP is private. Local commands that use `./admin-openrc.aws`, including
`make aws-smoke`, need network reachability to the MetalLB API VIPs. Use a VPN,
SSH tunnel or set `allocate_eips_for_metallb_vips = true`.

## 6. Networking model

Terraform creates two AWS subnets:

- management subnet: SSH, Sunbeam cluster traffic, Kubernetes, Juju, Ceph and
  MetalLB API VIPs.
- provider subnet: OpenStack external network and floating IP pool.

The **primary** control node has an ENI in both subnets; the other control nodes
and all workers only need the management subnet. The primary's management ENI
receives the MetalLB VIP secondary private IPs, and its provider ENI receives the
OpenStack floating IP secondary private IPs. The extra control nodes provide
K8s/Juju quorum (HA) but do not carry a second VIP anchor: AWS routes by ENI IP
assignment and does not honor ARP-based VIP takeover, so if the primary is lost
the external API endpoint is unavailable until it is restored. Endpoint-level HA
across nodes/AZs would require fronting the APIs with an AWS NLB.

By default OpenStack floating IPs are private AWS VPC IPs. To expose them
directly on the internet, set:

```hcl
allocate_eips_for_openstack_fips = true
```

That maps AWS Elastic IPs to the same secondary private IPs reserved for nested
OpenStack floating IPs. It consumes public IPv4 quota and can create AWS public
IPv4 hourly charges.

## 7. Destroy

To remove the AWS infrastructure:

```bash
make aws-destroy
```

If you want to reuse the EC2 nodes but wipe Sunbeam first, run:

```bash
ansible-playbook -i inventory/aws-hosts.yml -e @inventory/aws-vars.yml playbooks/99-destroy.yml -e confirm=DESTROY
```
