provider "proxmox" {
  insecure = var.proxmox_insecure
  min_tls  = "1.3"
}
