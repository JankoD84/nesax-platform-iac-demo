output "vm_ids" {
  description = "Proxmox VM IDs keyed by the logical VM identifier."
  value       = { for key, vm in proxmox_virtual_environment_vm.demo : key => vm.vm_id }
}

output "vm_names" {
  description = "VM names keyed by the logical VM identifier."
  value       = { for key, vm in proxmox_virtual_environment_vm.demo : key => vm.name }
}

output "configured_ipv4_addresses" {
  description = "Cloud-init IPv4 settings keyed by the logical VM identifier."
  value       = { for key, vm in var.vms : key => vm.ipv4_address }
}

output "reported_ipv4_addresses" {
  description = "Addresses reported by QEMU guest agent; empty when the agent is disabled."
  value       = { for key, vm in proxmox_virtual_environment_vm.demo : key => vm.ipv4_addresses }
}
