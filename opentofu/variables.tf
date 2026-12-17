variable "proxmox_insecure" {
  description = "Disable Proxmox API TLS certificate verification. Keep false outside isolated labs."
  type        = bool
  default     = false
  nullable    = false
}

variable "proxmox_node_name" {
  description = "Name of the Proxmox node where demo VMs will be created."
  type        = string

  validation {
    condition     = length(trimspace(var.proxmox_node_name)) > 0
    error_message = "proxmox_node_name must not be empty."
  }
}

variable "template_vm_id" {
  description = "VM ID of an existing cloud-init template."
  type        = number

  validation {
    condition     = var.template_vm_id >= 100 && var.template_vm_id <= 999999999 && var.template_vm_id == floor(var.template_vm_id)
    error_message = "template_vm_id must be a valid Proxmox VM ID between 100 and 999999999."
  }
}

variable "datastore_id" {
  description = "Datastore used for cloned disks and the cloud-init disk."
  type        = string
  default     = "local-lvm"

  validation {
    condition     = length(trimspace(var.datastore_id)) > 0
    error_message = "datastore_id must not be empty."
  }
}

variable "network_bridge" {
  description = "Proxmox Linux bridge attached to each VM."
  type        = string
  default     = "vmbr0"

  validation {
    condition     = length(trimspace(var.network_bridge)) > 0
    error_message = "network_bridge must not be empty."
  }
}

variable "network_vlan_id" {
  description = "Optional VLAN tag for VM network interfaces."
  type        = number
  default     = null

  validation {
    condition     = var.network_vlan_id == null || (var.network_vlan_id >= 1 && var.network_vlan_id <= 4094 && var.network_vlan_id == floor(var.network_vlan_id))
    error_message = "network_vlan_id must be null or a VLAN ID between 1 and 4094."
  }
}

variable "cloud_init_username" {
  description = "Cloud-init user that receives the configured SSH public keys."
  type        = string
  default     = "demo"

  validation {
    condition     = can(regex("^[a-z_][a-z0-9_-]*$", var.cloud_init_username))
    error_message = "cloud_init_username must be a lowercase Linux username."
  }
}

variable "ssh_public_keys" {
  description = "SSH public keys installed for the cloud-init user."
  type        = list(string)

  validation {
    condition     = length(var.ssh_public_keys) > 0 && alltrue([for key in var.ssh_public_keys : length(trimspace(key)) > 0])
    error_message = "Provide at least one non-empty SSH public key."
  }
}

variable "qemu_agent_enabled" {
  description = "Enable the QEMU guest agent. The template must contain a working agent before enabling this."
  type        = bool
  default     = false
  nullable    = false
}

variable "cpu_type" {
  description = "CPU model exposed to the cloned VMs."
  type        = string
  default     = "x86-64-v2-AES"
  nullable    = false
}

variable "vms" {
  description = "Map of demo VMs keyed by a stable logical identifier."
  type = map(object({
    name         = string
    vm_id        = number
    cpu_cores    = number
    memory_mb    = number
    ipv4_address = optional(string, "dhcp")
    ipv4_gateway = optional(string)
    tags         = optional(list(string), [])
  }))

  validation {
    condition     = length(var.vms) > 0
    error_message = "At least one VM must be defined."
  }

  validation {
    condition = alltrue([
      for vm in var.vms : can(regex("^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$", vm.name))
    ])
    error_message = "Each VM name must be a lowercase DNS-compatible name."
  }

  validation {
    condition = alltrue([
      for vm in var.vms : vm.vm_id >= 100 && vm.vm_id <= 999999999 && vm.vm_id == floor(vm.vm_id)
    ])
    error_message = "Each VM ID must be between 100 and 999999999."
  }

  validation {
    condition     = length(distinct([for vm in var.vms : vm.vm_id])) == length(var.vms)
    error_message = "VM IDs must be unique."
  }

  validation {
    condition     = length(distinct([for vm in var.vms : vm.name])) == length(var.vms)
    error_message = "VM names must be unique."
  }

  validation {
    condition     = alltrue([for vm in var.vms : vm.cpu_cores >= 1 && vm.cpu_cores <= 32 && vm.cpu_cores == floor(vm.cpu_cores)])
    error_message = "Each VM must have between 1 and 32 CPU cores."
  }

  validation {
    condition     = alltrue([for vm in var.vms : vm.memory_mb >= 512 && vm.memory_mb <= 65536 && vm.memory_mb == floor(vm.memory_mb)])
    error_message = "Each VM must have between 512 and 65536 MiB of memory."
  }

  validation {
    condition = alltrue([
      for vm in var.vms : vm.ipv4_address == "dhcp" || (can(cidrhost(vm.ipv4_address)) && can(regex("^[0-9.]+/[0-9]+$", vm.ipv4_address)))
    ])
    error_message = "Each ipv4_address must be dhcp or an IPv4 address in CIDR notation."
  }

  validation {
    condition = alltrue([
      for vm in var.vms : vm.ipv4_address != "dhcp" || vm.ipv4_gateway == null
    ])
    error_message = "ipv4_gateway must be omitted when ipv4_address is dhcp."
  }

  validation {
    condition = alltrue([
      for vm in var.vms : vm.ipv4_gateway == null || (can(cidrhost("${vm.ipv4_gateway}/32")) && can(regex("^[0-9.]+$", vm.ipv4_gateway)))
    ])
    error_message = "Each ipv4_gateway must be a valid IPv4 address without CIDR notation."
  }
}
