resource "proxmox_virtual_environment_vm" "demo" {
  for_each = var.vms

  name        = each.value.name
  description = "Nesax IaC learning demo; managed by OpenTofu"
  node_name   = var.proxmox_node_name
  vm_id       = each.value.vm_id
  tags        = concat(["demo", "opentofu"], each.value.tags)

  started         = true
  on_boot         = false
  stop_on_destroy = true

  agent {
    enabled = var.qemu_agent_enabled
  }

  clone {
    vm_id        = var.template_vm_id
    datastore_id = var.datastore_id
    full         = true
  }

  cpu {
    cores   = each.value.cpu_cores
    sockets = 1
    type    = var.cpu_type
  }

  memory {
    dedicated = each.value.memory_mb
    floating  = 0
  }

  initialization {
    datastore_id = var.datastore_id

    ip_config {
      ipv4 {
        address = each.value.ipv4_address
        gateway = each.value.ipv4_gateway
      }
    }

    user_account {
      username = var.cloud_init_username
      keys     = var.ssh_public_keys
    }
  }

  network_device {
    bridge  = var.network_bridge
    model   = "virtio"
    vlan_id = var.network_vlan_id
  }
}
