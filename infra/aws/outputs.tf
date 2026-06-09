output "ansible_inventory" {
  description = "Generated Ansible inventory file."
  value       = local_file.ansible_inventory.filename
}

output "ansible_vars" {
  description = "Generated Ansible variable file."
  value       = local_file.ansible_vars.filename
}

output "control_ssh" {
  description = "SSH command for the primary Sunbeam control node (the bootstrap node carrying the API VIPs and provider ENI)."
  value       = "ssh -i ${pathexpand(var.ssh_private_key_path)} ${var.deploy_user}@${local.control_ansible_hosts[0]}"
}

output "control_ssh_all" {
  description = "SSH commands for every control node, keyed by hostname."
  value       = { for i, name in local.control_names : name => "ssh -i ${pathexpand(var.ssh_private_key_path)} ${var.deploy_user}@${local.control_ansible_hosts[i]}" }
}

output "node_management_ips" {
  description = "Private management IPs used for Sunbeam clustering."
  value = merge(
    { for i, name in local.control_names : name => local.control_management_ips[i] },
    { for i, name in local.compute_names : name => local.compute_management_ips[i] }
  )
}

output "node_ssh_hosts" {
  description = "Addresses written as ansible_host in the generated inventory."
  value = merge(
    { for i, name in local.control_names : name => local.control_ansible_hosts[i] },
    { for i, name in local.compute_names : name => local.compute_ansible_hosts[i] }
  )
}

output "metallb_range" {
  description = "MetalLB API VIP range assigned as secondary private IPs on the control node management ENI."
  value       = local.metallb_range
}

output "openstack_floating_ip_range" {
  description = "OpenStack floating IP range assigned as secondary private IPs on the control node provider ENI."
  value       = local.floating_ip_range
}

output "openstack_fip_elastic_ips" {
  description = "Optional AWS Elastic IPs mapped to OpenStack floating IP private addresses."
  value       = { for private_ip, eip in aws_eip.openstack_fip : private_ip => eip.public_ip }
}

output "metallb_elastic_ips" {
  description = "Optional AWS Elastic IPs mapped to OpenStack API VIP private addresses."
  value       = { for private_ip, eip in aws_eip.metallb_vip : private_ip => eip.public_ip }
}
