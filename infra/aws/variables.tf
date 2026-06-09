variable "aws_region" {
  description = "AWS region to deploy into."
  type        = string
  default     = "eu-west-2"
}

variable "aws_profile" {
  description = "Optional AWS CLI profile for the AWS provider. Leave null to use the default provider credential chain."
  type        = string
  default     = null
}

variable "project_name" {
  description = "Name prefix applied to AWS resources."
  type        = string
  default     = "onprem-cloud"
}

variable "environment" {
  description = "Environment label used in names and tags."
  type        = string
  default     = "aws"
}

variable "tags" {
  description = "Additional tags to apply to all taggable AWS resources."
  type        = map(string)
  default     = {}
}

variable "admin_cidr_blocks" {
  description = "CIDR blocks allowed to SSH to the nodes and reach OpenStack API/FIP ports. Use your current public IP as /32 for normal use."
  type        = list(string)
}

variable "additional_admin_cidr_blocks" {
  description = "Extra CIDR blocks allowed to SSH/API/FIP ports in addition to admin_cidr_blocks."
  type        = list(string)
  default     = []
}

variable "vpc_cidr" {
  description = "CIDR for the AWS VPC."
  type        = string
  default     = "10.44.0.0/16"
}

variable "management_subnet_cidr" {
  description = "Subnet used for SSH, Sunbeam management, Kubernetes, Juju, Ceph and MetalLB API VIPs."
  type        = string
  default     = "10.44.0.0/24"
}

variable "provider_subnet_cidr" {
  description = "Subnet attached to the control node provider ENI for OpenStack external/floating IP traffic."
  type        = string
  default     = "10.44.1.0/24"
}

variable "availability_zone" {
  description = "Optional AZ to place all nodes in. Leave null to use the first available AZ in the region."
  type        = string
  default     = null
}

variable "assign_public_ips" {
  description = "Assign public IPv4 addresses to the EC2 nodes for direct Ansible SSH access."
  type        = bool
  default     = true
}

variable "key_name" {
  description = "Existing EC2 key pair name. If null, Terraform creates one from ssh_public_key_path."
  type        = string
  default     = null
}

variable "ssh_public_key_path" {
  description = "Public SSH key imported into EC2 when key_name is null."
  type        = string
  default     = "~/.ssh/id_ed25519.pub"
}

variable "ssh_public_key" {
  description = "Public SSH key material imported into EC2 when key_name is null. Takes precedence over ssh_public_key_path."
  type        = string
  default     = null
}

variable "ssh_private_key_path" {
  description = "Private SSH key path written into generated Ansible inventory."
  type        = string
  default     = "~/.ssh/id_ed25519"
}

variable "deploy_user" {
  description = "Ubuntu login user used by Ansible and Sunbeam."
  type        = string
  default     = "ubuntu"
}

variable "node_domain" {
  description = "Internal FQDN suffix written into /etc/hosts for Sunbeam cluster names."
  type        = string
  default     = "aws.local"
}

variable "control_instance_type" {
  description = "Control-plane EC2 instance type. Must support nested virtualization when enable_nested_virtualization is true."
  type        = string
  default     = "m8i.xlarge"

  validation {
    condition     = can(regex("^(c|m|r)8i", var.control_instance_type)) || can(regex("\\.metal$", var.control_instance_type))
    error_message = "Use a C8i, M8i, or R8i family instance type for nested virtualization, or a .metal instance type with enable_nested_virtualization=false."
  }
}

variable "control_count" {
  description = "Number of control-plane nodes. Use 3 (or 5) for an HA control plane; the K8s/dqlite and Juju controller maintain quorum across an odd number of nodes. 1 = non-HA single control node."
  type        = number
  default     = 3

  validation {
    condition     = var.control_count == 1 || (var.control_count >= 3 && var.control_count % 2 == 1)
    error_message = "control_count must be 1 or an odd number >= 3 (e.g. 1, 3, 5) so the control plane keeps quorum."
  }
}

variable "compute_instance_type" {
  description = "Compute/storage EC2 instance type. Must support nested virtualization when enable_nested_virtualization is true."
  type        = string
  default     = "r8i.xlarge"

  validation {
    condition     = can(regex("^(c|m|r)8i", var.compute_instance_type)) || can(regex("\\.metal$", var.compute_instance_type))
    error_message = "Use a C8i, M8i, or R8i family instance type for nested virtualization, or a .metal instance type with enable_nested_virtualization=false."
  }
}

variable "compute_use_spot" {
  description = "Run the compute/storage workers as EC2 Spot instances to cut cost. Workers can be interrupted; the control node always stays on-demand."
  type        = bool
  default     = true
}

variable "compute_count" {
  description = "Number of compute/storage workers. Use >= 3 for an HA MicroCeph storage set, or 1 for a minimal/eval deployment (single OSD, single-replica Ceph — not HA)."
  type        = number
  default     = 3

  validation {
    condition     = var.compute_count == 1 || var.compute_count >= 3
    error_message = "compute_count must be 1 (minimal/eval, single-OSD Ceph) or >= 3 (HA MicroCeph)."
  }
}

variable "enable_nested_virtualization" {
  description = "Enable AWS EC2 nested virtualization CPU option on all nodes."
  type        = bool
  default     = true
}

variable "control_root_volume_size_gb" {
  description = "Root EBS volume size for the control node."
  type        = number
  default     = 120
}

variable "compute_root_volume_size_gb" {
  description = "Root EBS volume size for each compute node."
  type        = number
  default     = 250
}

variable "ceph_volume_size_gb" {
  description = "Dedicated EBS volume size attached to each compute node for MicroCeph OSD storage."
  type        = number
  default     = 250
}

variable "volume_type" {
  description = "EBS volume type for root and Ceph data volumes."
  type        = string
  default     = "gp3"
}

variable "volume_encrypted" {
  description = "Encrypt EBS volumes."
  type        = bool
  default     = true
}

variable "control_management_host_number" {
  description = "First host number inside management_subnet_cidr for the control nodes (cloud-1). Additional control nodes increment by one (cloud-2 = +1, ...)."
  type        = number
  default     = 11
}

variable "compute_management_start_host_number" {
  description = "First host number inside management_subnet_cidr for the first worker. Must sit above the control range (control_management_host_number + control_count). Later workers increment by one."
  type        = number
  default     = 14
}

variable "control_provider_host_number" {
  description = "Primary host number inside provider_subnet_cidr for the control node provider ENI."
  type        = number
  default     = 11
}

variable "metallb_start_host_number" {
  description = "First host number in management_subnet_cidr reserved for MetalLB OpenStack API VIPs."
  type        = number
  default     = 20
}

variable "metallb_end_host_number" {
  description = "Last host number in management_subnet_cidr reserved for MetalLB OpenStack API VIPs."
  type        = number
  default     = 29
}

variable "floating_start_host_number" {
  description = "First host number in provider_subnet_cidr reserved for OpenStack floating IPs."
  type        = number
  default     = 20
}

variable "floating_end_host_number" {
  description = "Last host number in provider_subnet_cidr reserved for OpenStack floating IPs."
  type        = number
  default     = 29
}

variable "allocate_eips_for_openstack_fips" {
  description = "Associate AWS Elastic IPs to each OpenStack floating IP private address for direct internet reachability. This consumes public IPv4 quota."
  type        = bool
  default     = false
}

variable "allocate_eips_for_metallb_vips" {
  description = "Associate AWS Elastic IPs to MetalLB API VIP private addresses. This consumes public IPv4 quota and is usually unnecessary if you use SSH/VPN into the VPC."
  type        = bool
  default     = false
}

variable "control_provider_nic_name" {
  description = "Linux interface name expected for the second ENI on Ubuntu/Nitro instances."
  type        = string
  default     = "ens6"
}

variable "dns_nameservers" {
  description = "DNS resolvers passed to OpenStack tenant instances."
  type        = list(string)
  default     = ["1.1.1.1", "8.8.8.8"]
}

variable "ntp_servers" {
  description = "NTP source configured through chrony on all nodes."
  type        = string
  default     = "169.254.169.123 ntp.ubuntu.com"
}

variable "snap_channel" {
  description = "Canonical OpenStack snap channel."
  type        = string
  default     = "2024.1/stable"
}

variable "demo_user_password" {
  description = "Demo OpenStack user's password used by Sunbeam configure."
  type        = string
  sensitive   = true
  default     = "change-me-demo-pass"
}

variable "run_demo_setup" {
  description = "Let Sunbeam create the demo project, user and network."
  type        = bool
  default     = true
}

variable "demo_internal_cidr" {
  description = "OpenStack demo tenant network CIDR."
  type        = string
  default     = "192.168.122.0/24"
}

variable "enable_ec2_instance_connect" {
  description = "Allow browser-based EC2 Instance Connect by opening SSH to the EC2 Instance Connect service IP range for var.aws_region. The range is pulled from AWS's published ip-ranges, so it stays current. The admin_cidr_blocks rule already covers direct SSH from your own IP; this is a console fallback for when that IP changes."
  type        = bool
  default     = true
}
