variable "proxmox_url" {
  default = "https://10.0.20.11:8006"
  type    = string
}

variable "node_name" {
  default = "indy"
  type    = string
}

variable "datastore_boot" {
  description = "Datastore for the VM boot disk"
  default     = "lvm"
  type        = string
}

variable "vm_id" {
  default = 301
  type    = number
}

variable "boot_size" {
  default = 20
  type    = number
}

variable "cpu_cores" {
  default = 2
  type    = number
}

variable "memory" {
  default = 4096
  type    = number
}

variable "net_bridge" {
  default = "vmbr0"
  type    = string
}

variable "net_mtu" {
  default = 9000
  type    = number
}

variable "home_assistant_ip" {
  default = "10.0.20.23"
  type    = string
}

variable "ha_vlan30_ip" {
  default = "10.0.30.22"
  type    = string
}

variable "initial_user" {
  description = "Username for cloud-init injection"
  default     = "bhamm"
  type        = string
}

variable "ssh_keys" {
  type = list(string)
  default = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKKsS2H4frdi7AvzkGMPMRaQ+B46Af5oaRFtNJY3uCHt blake.j.hamm@gmail.com"
  ]
}
