provider "proxmox" {
  endpoint = var.proxmox_url
  insecure = true
}

data "proxmox_file" "nixos_image" {
  content_type = "iso"
  datastore_id = "cephfs"
  node_name    = var.node_name
  file_name    = "nixos.img"
}

resource "proxmox_virtual_environment_vm" "home_assistant" {
  name          = "home-assistant"
  node_name     = var.node_name
  vm_id         = var.vm_id
  tags          = ["tofu", "nixos", "indy"]
  machine       = "q35"
  scsi_hardware = "virtio-scsi-single"
  bios          = "ovmf"

  started         = true
  on_boot         = true
  stop_on_destroy = true
  reboot          = true

  # Home Assistant's mutable state (.storage: auth users, entity/device
  # registries, long-lived tokens) exists only on this VM's disk, so an
  # accidental replace is data loss. A deliberate rebuild removes this
  # block in the change that does it.
  lifecycle {
    prevent_destroy = true
  }

  agent {
    enabled = true
    trim    = true
    type    = "virtio"
  }

  cpu {
    cores = var.cpu_cores
    type  = "host"
  }

  memory {
    dedicated = var.memory
    floating  = 0
  }

  # NIC 1: VLAN 20 (Storage/Services)
  network_device {
    model   = "virtio"
    bridge  = var.net_bridge
    vlan_id = 20
    mtu     = var.net_mtu
  }

  # NIC 2: VLAN 30 (Kubernetes/Prometheus)
  network_device {
    model   = "virtio"
    bridge  = var.net_bridge
    vlan_id = 30
    mtu     = var.net_mtu
  }

  boot_order = ["scsi0"]

  operating_system {
    type = "l26"
  }

  efi_disk {
    datastore_id = var.datastore_boot
    type         = "4m"
  }

  # Main OS disk: raw image placed on lvm
  disk {
    datastore_id = var.datastore_boot
    file_id      = data.proxmox_file.nixos_image.id
    interface    = "scsi0"
    iothread     = true
    cache        = "writethrough"
    discard      = "on"
    ssd          = true
    size         = var.boot_size
    file_format  = "raw"
  }

  # Serial device for boot debugging (matches console=ttyS0 kernel param)
  serial_device {
    device = "socket"
  }

  # Cloud-Init on ide2 (standard Proxmox cloud-init location)
  initialization {
    datastore_id = var.datastore_boot
    interface    = "ide2"
    ip_config {
      ipv4 {
        address = "${var.home_assistant_ip}/24"
        gateway = "10.0.20.2"
      }
    }
    ip_config {
      ipv4 {
        address = "${var.ha_vlan30_ip}/24"
        gateway = "10.0.30.2"
      }
    }
    dns {
      domain  = ""
      servers = ["10.0.9.2"]
    }
    user_account {
      username = var.initial_user
      keys     = var.ssh_keys
    }
  }
}
