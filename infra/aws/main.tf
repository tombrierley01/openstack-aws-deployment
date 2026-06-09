data "aws_availability_zones" "available" {
  state = "available"
}

data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"]

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }

  filter {
    name   = "architecture"
    values = ["x86_64"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

locals {
  name_prefix       = "${var.project_name}-${var.environment}"
  availability_zone = coalesce(var.availability_zone, data.aws_availability_zones.available.names[0])

  control_names = [for i in range(var.control_count) : "cloud-${i + 1}"]
  compute_names = [for i in range(var.compute_count) : "cloud-${var.control_count + 1 + i}"]

  control_management_ips = [
    for i in range(var.control_count) :
    cidrhost(var.management_subnet_cidr, var.control_management_host_number + i)
  ]
  compute_management_ips = [
    for i in range(var.compute_count) :
    cidrhost(var.management_subnet_cidr, var.compute_management_start_host_number + i)
  ]

  control_provider_ip = cidrhost(var.provider_subnet_cidr, var.control_provider_host_number)
  metallb_ips = [
    for host_number in range(var.metallb_start_host_number, var.metallb_end_host_number + 1) :
    cidrhost(var.management_subnet_cidr, host_number)
  ]
  floating_ips = [
    for host_number in range(var.floating_start_host_number, var.floating_end_host_number + 1) :
    cidrhost(var.provider_subnet_cidr, host_number)
  ]

  metallb_range     = "${local.metallb_ips[0]}-${local.metallb_ips[length(local.metallb_ips) - 1]}"
  floating_ip_range = "${local.floating_ips[0]}-${local.floating_ips[length(local.floating_ips) - 1]}"

  effective_key_name = var.key_name != null ? var.key_name : aws_key_pair.deployer[0].key_name
  admin_cidr_blocks  = distinct(concat(var.admin_cidr_blocks, var.additional_admin_cidr_blocks))

  control_ansible_hosts = [
    for i in range(var.control_count) :
    var.assign_public_ips ? aws_instance.control[i].public_ip : local.control_management_ips[i]
  ]
  compute_ansible_hosts = [
    for i in range(var.compute_count) :
    var.assign_public_ips ? aws_instance.compute[i].public_ip : local.compute_management_ips[i]
  ]

  ceph_disk_paths = [
    for i in range(var.compute_count) :
    "/dev/disk/by-id/nvme-Amazon_Elastic_Block_Store_${replace(aws_ebs_volume.ceph[i].id, "-", "")}"
  ]

  ansible_inventory = {
    all = {
      vars = {
        ansible_user                 = var.deploy_user
        ansible_ssh_private_key_file = pathexpand(var.ssh_private_key_path)
        ansible_python_interpreter   = "/usr/bin/python3"
      }
      children = {
        # control_primary holds the single bootstrap node (control,network).
        # control_join holds the extra control nodes that token-join for HA.
        # Both are children of `control`, so group_vars/control.yml and the
        # preflight/RAM checks that key on groups['control'] still cover all of
        # them, while the bootstrap/configure/verify plays target control_primary
        # and the join play targets control_join.
        control = {
          children = {
            control_primary = {
              hosts = {
                (local.control_names[0]) = {
                  ansible_host       = local.control_ansible_hosts[0]
                  node_management_ip = local.control_management_ips[0]
                  node_fqdn          = "${local.control_names[0]}.${var.node_domain}"
                }
              }
            }
            control_join = {
              hosts = {
                for i in range(1, var.control_count) :
                local.control_names[i] => {
                  ansible_host       = local.control_ansible_hosts[i]
                  node_management_ip = local.control_management_ips[i]
                  node_fqdn          = "${local.control_names[i]}.${var.node_domain}"
                }
              }
            }
          }
        }
        compute = {
          hosts = {
            for i, name in local.compute_names :
            name => {
              ansible_host       = local.compute_ansible_hosts[i]
              node_management_ip = local.compute_management_ips[i]
              node_fqdn          = "${name}.${var.node_domain}"
              ceph_osd_disk      = local.ceph_disk_paths[i]
            }
          }
        }
      }
    }
  }

  ansible_vars = {
    snap_channel       = var.snap_channel
    deploy_user        = var.deploy_user
    primary_roles      = "control,network"
    control_join_roles = "control"
    worker_roles       = "compute,storage"

    management_cidr = var.management_subnet_cidr
    metallb_range   = local.metallb_range

    external_network_cidr    = var.provider_subnet_cidr
    external_network_gateway = cidrhost(var.provider_subnet_cidr, 1)
    external_ip_range        = local.floating_ip_range
    external_nic             = var.control_provider_nic_name
    external_vlan            = 0

    dns_nameservers = join(" ", var.dns_nameservers)
    ntp_servers     = var.ntp_servers

    run_demo_setup              = var.run_demo_setup
    demo_internal_cidr          = var.demo_internal_cidr
    demo_user_password          = var.demo_user_password
    demo_remote_access_location = "remote"

    proxy_required = false
    http_proxy     = ""
    https_proxy    = ""
    no_proxy       = "127.0.0.1,localhost,${var.management_subnet_cidr},${var.provider_subnet_cidr}"

    min_cores          = 4
    min_ram_mb_control = 15000
    min_ram_mb_compute = 30000
    min_root_disk_gb   = 100

    remote_home          = "/home/${var.deploy_user}"
    manifest_remote_path = "/home/${var.deploy_user}/manifest.yaml"
    openrc_remote_path   = "/home/${var.deploy_user}/admin-openrc"
    openrc_local_path    = "./admin-openrc.aws"
  }
}

resource "aws_key_pair" "deployer" {
  count      = var.key_name == null ? 1 : 0
  key_name   = "${local.name_prefix}-deployer"
  public_key = var.ssh_public_key != null ? var.ssh_public_key : file(pathexpand(var.ssh_public_key_path))
}

resource "aws_vpc" "this" {
  cidr_block           = var.vpc_cidr
  enable_dns_hostnames = true
  enable_dns_support   = true

  tags = {
    Name = "${local.name_prefix}-vpc"
  }
}

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id

  tags = {
    Name = "${local.name_prefix}-igw"
  }
}

resource "aws_subnet" "management" {
  vpc_id                  = aws_vpc.this.id
  cidr_block              = var.management_subnet_cidr
  availability_zone       = local.availability_zone
  map_public_ip_on_launch = var.assign_public_ips

  tags = {
    Name = "${local.name_prefix}-management"
  }
}

resource "aws_subnet" "provider" {
  vpc_id                  = aws_vpc.this.id
  cidr_block              = var.provider_subnet_cidr
  availability_zone       = local.availability_zone
  map_public_ip_on_launch = false

  tags = {
    Name = "${local.name_prefix}-provider"
  }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.this.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.this.id
  }

  tags = {
    Name = "${local.name_prefix}-public"
  }
}

resource "aws_route_table_association" "management" {
  subnet_id      = aws_subnet.management.id
  route_table_id = aws_route_table.public.id
}

resource "aws_route_table_association" "provider" {
  subnet_id      = aws_subnet.provider.id
  route_table_id = aws_route_table.public.id
}

# EC2 Instance Connect service IP range for this region, fetched from AWS's
# published ip-ranges so the SSH allow-list below never goes stale.
data "aws_ip_ranges" "ec2_instance_connect" {
  count    = var.enable_ec2_instance_connect ? 1 : 0
  regions  = [var.aws_region]
  services = ["ec2_instance_connect"]
}

resource "aws_security_group" "nodes" {
  name        = "${local.name_prefix}-nodes"
  description = "Sunbeam OpenStack nodes"
  vpc_id      = aws_vpc.this.id

  ingress {
    description = "Cluster and provider traffic inside the VPC"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = [var.vpc_cidr]
  }

  ingress {
    description = "Admin TCP access"
    from_port   = 0
    to_port     = 65535
    protocol    = "tcp"
    cidr_blocks = local.admin_cidr_blocks
  }

  ingress {
    description = "Admin ICMP access"
    from_port   = -1
    to_port     = -1
    protocol    = "icmp"
    cidr_blocks = local.admin_cidr_blocks
  }

  # Browser-based EC2 Instance Connect: AWS proxies the SSH session from its own
  # service IPs, not your IP, so the admin_cidr_blocks rule does not cover it.
  dynamic "ingress" {
    for_each = var.enable_ec2_instance_connect ? [1] : []
    content {
      description = "EC2 Instance Connect (browser SSH)"
      from_port   = 22
      to_port     = 22
      protocol    = "tcp"
      cidr_blocks = data.aws_ip_ranges.ec2_instance_connect[0].cidr_blocks
    }
  }

  egress {
    description = "Outbound internet for apt, snaps and cloud images"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "${local.name_prefix}-nodes"
  }
}

resource "aws_instance" "control" {
  count                       = var.control_count
  ami                         = data.aws_ami.ubuntu.id
  instance_type               = var.control_instance_type
  key_name                    = local.effective_key_name
  subnet_id                   = aws_subnet.management.id
  private_ip                  = local.control_management_ips[count.index]
  # MetalLB API VIPs and the provider ENI live on the primary control node only,
  # so the OpenStack/Juju API endpoints stay reachable VPC-wide from one place.
  # The extra control nodes provide K8s/dqlite + Juju controller quorum (HA), not
  # a second VIP anchor (AWS does not honor ARP-based VIP takeover between ENIs).
  secondary_private_ips       = count.index == 0 ? local.metallb_ips : []
  associate_public_ip_address = var.assign_public_ips
  vpc_security_group_ids      = [aws_security_group.nodes.id]
  source_dest_check           = false

  dynamic "cpu_options" {
    for_each = var.enable_nested_virtualization ? [1] : []
    content {
      nested_virtualization = "enabled"
    }
  }

  root_block_device {
    volume_size = var.control_root_volume_size_gb
    volume_type = var.volume_type
    encrypted   = var.volume_encrypted
  }

  user_data = templatefile("${path.module}/templates/cloud-init.yaml.tftpl", {
    hostname    = local.control_names[count.index]
    fqdn        = "${local.control_names[count.index]}.${var.node_domain}"
    deploy_user = var.deploy_user
    # Only the primary carries the provider ENI, so only it gets the provider NIC
    # netplan stanza; the other control nodes have no second ENI to configure.
    provider_nic_name = count.index == 0 ? var.control_provider_nic_name : ""
  })

  tags = {
    Name = "${local.name_prefix}-${local.control_names[count.index]}"
    Role = count.index == 0 ? "control-network" : "control"
  }
}

resource "aws_instance" "compute" {
  count                       = var.compute_count
  ami                         = data.aws_ami.ubuntu.id
  instance_type               = var.compute_instance_type
  key_name                    = local.effective_key_name
  subnet_id                   = aws_subnet.management.id
  private_ip                  = local.compute_management_ips[count.index]
  associate_public_ip_address = var.assign_public_ips
  vpc_security_group_ids      = [aws_security_group.nodes.id]

  dynamic "cpu_options" {
    for_each = var.enable_nested_virtualization ? [1] : []
    content {
      nested_virtualization = "enabled"
    }
  }

  # Optional Spot purchasing for the workers (cheaper, interruptible). One-time
  # requests terminate on interruption; the control node stays on-demand.
  dynamic "instance_market_options" {
    for_each = var.compute_use_spot ? [1] : []
    content {
      market_type = "spot"
      spot_options {
        spot_instance_type             = "one-time"
        instance_interruption_behavior = "terminate"
      }
    }
  }

  root_block_device {
    volume_size = var.compute_root_volume_size_gb
    volume_type = var.volume_type
    encrypted   = var.volume_encrypted
  }

  user_data = templatefile("${path.module}/templates/cloud-init.yaml.tftpl", {
    hostname          = local.compute_names[count.index]
    fqdn              = "${local.compute_names[count.index]}.${var.node_domain}"
    deploy_user       = var.deploy_user
    provider_nic_name = ""
  })

  tags = {
    Name = "${local.name_prefix}-${local.compute_names[count.index]}"
    Role = "compute-storage"
  }
}

resource "aws_network_interface" "control_provider" {
  subnet_id         = aws_subnet.provider.id
  private_ips       = concat([local.control_provider_ip], local.floating_ips)
  security_groups   = [aws_security_group.nodes.id]
  source_dest_check = false

  tags = {
    Name = "${local.name_prefix}-control-provider"
    Role = "openstack-provider"
  }
}

resource "aws_network_interface_attachment" "control_provider" {
  instance_id          = aws_instance.control[0].id
  network_interface_id = aws_network_interface.control_provider.id
  device_index         = 1
}

resource "aws_ebs_volume" "ceph" {
  count             = var.compute_count
  availability_zone = local.availability_zone
  size              = var.ceph_volume_size_gb
  type              = var.volume_type
  encrypted         = var.volume_encrypted

  tags = {
    Name = "${local.name_prefix}-${local.compute_names[count.index]}-ceph"
    Role = "microceph-osd"
  }
}

resource "aws_volume_attachment" "ceph" {
  count       = var.compute_count
  device_name = "/dev/sdf"
  volume_id   = aws_ebs_volume.ceph[count.index].id
  instance_id = aws_instance.compute[count.index].id
}

resource "aws_eip" "openstack_fip" {
  for_each                  = var.allocate_eips_for_openstack_fips ? toset(local.floating_ips) : toset([])
  domain                    = "vpc"
  network_interface         = aws_network_interface.control_provider.id
  associate_with_private_ip = each.key

  depends_on = [aws_internet_gateway.this]

  tags = {
    Name = "${local.name_prefix}-openstack-${replace(each.key, ".", "-")}"
    Role = "openstack-floating-ip"
  }
}

resource "aws_eip" "metallb_vip" {
  for_each                  = var.allocate_eips_for_metallb_vips ? toset(local.metallb_ips) : toset([])
  domain                    = "vpc"
  network_interface         = aws_instance.control[0].primary_network_interface_id
  associate_with_private_ip = each.key

  depends_on = [aws_internet_gateway.this]

  tags = {
    Name = "${local.name_prefix}-metallb-${replace(each.key, ".", "-")}"
    Role = "openstack-api-vip"
  }
}

resource "local_file" "ansible_inventory" {
  filename        = "${path.module}/../../inventory/aws-hosts.yml"
  file_permission = "0644"
  content         = "# Generated by Terraform in infra/aws. Do not edit by hand.\n${yamlencode(local.ansible_inventory)}"
}

resource "local_file" "ansible_vars" {
  filename        = "${path.module}/../../inventory/aws-vars.yml"
  file_permission = "0600"
  content         = "# Generated by Terraform in infra/aws. Contains the demo password if run_demo_setup is true.\n${yamlencode(local.ansible_vars)}"
}
