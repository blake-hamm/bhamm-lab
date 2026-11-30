resource "talos_machine_secrets" "this" {
  talos_version = var.talos_version
}

data "talos_client_configuration" "this" {
  cluster_name         = var.environment
  client_configuration = talos_machine_secrets.this.client_configuration
  nodes                = [for node in local.master_nodes : node.ip]
  endpoints            = [for node in local.master_nodes : node.ip]
}

resource "terraform_data" "cilium_bootstrap_inline_manifests" {
  input = [
    {
      name     = "cilium-bootstrap"
      contents = local.cilium_install
    },
    {
      name = "cilium-values"
      contents = yamlencode({
        apiVersion = "v1"
        kind       = "ConfigMap"
        metadata = {
          name      = "cilium-values"
          namespace = "kube-system"
        }
        data = {
          "values.yaml" = local.cilium_values
        }
      })
    }
  ]
}

data "talos_machine_configuration" "this" {
  for_each         = local.all_nodes
  cluster_name     = var.environment
  cluster_endpoint = "https://${local.cluster_endpoint}:6443"
  talos_version    = var.talos_version
  machine_type     = each.value.machine_type
  machine_secrets  = talos_machine_secrets.this.machine_secrets
  config_patches = [
    templatefile("${path.module}/config/common.yaml.tftpl", {
      schematic_id     = each.value.schematic_id
      talos_version    = var.talos_version
      node_name        = each.value.host_node
      cluster_name     = var.environment
      hostname         = each.key
      ip               = each.value.ip
      mtu              = var.mtu
      gateway          = var.network_gateway
      vip              = each.value.vip
      interface        = each.value.interface
      taint            = try(each.value.taint, "")
      vlan_id          = var.vlan_id
      nameservers      = var.dns_servers
      machine_tier     = each.value.machine_tier
      type             = each.value.is_vm ? "vm" : "metal"
      is_amd_gpu       = each.value.vm_type == "amd-r9700"
      node_label_gpu   = each.value.node_label_gpu
      gpu_power_cap_mw = each.value.gpu_power_cap_mw
    }), each.value.machine_type == "controlplane" ?
    templatefile("${path.module}/config/master.yaml.tftpl", {
      # kubelet = var.cluster.kubelet
      extra_manifests = jsonencode(var.extra_manifests)
      # api_server = var.cluster.api_server
      inline_manifests = jsonencode(terraform_data.cilium_bootstrap_inline_manifests.output)
    }) : "",
    each.value.disk_size_user != null ?
    templatefile("${path.module}/config/user-volume-config-amd-r9700.yaml.tftpl", {
      disk_size_user = each.value.disk_size_user
    }) : ""
  ]
}

resource "talos_machine_configuration_apply" "vms" {
  depends_on = [proxmox_virtual_environment_vm.this]
  for_each   = { for k, v in local.all_nodes : k => v if v.is_vm }

  node                        = each.value.ip
  client_configuration        = talos_machine_secrets.this.client_configuration
  machine_configuration_input = data.talos_machine_configuration.this[each.key].machine_configuration

  lifecycle {
    replace_triggered_by = [proxmox_virtual_environment_vm.this[each.key]]
  }
}

resource "talos_machine_configuration_apply" "bare_metal" {
  depends_on = [talos_machine_configuration_apply.vms]
  for_each   = { for k, v in local.all_nodes : k => v if !v.is_vm }

  node                        = each.value.ip
  client_configuration        = talos_machine_secrets.this.client_configuration
  machine_configuration_input = data.talos_machine_configuration.this[each.key].machine_configuration
  config_patches = [
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "ExtensionServiceConfig"
      name       = "nut-client"
      configFiles = [
        {
          content   = <<-EOT
            MONITOR cyberpower@10.0.9.4 1 nut-admin ${var.nut_password} secondary
            SHUTDOWNCMD "/sbin/poweroff"
            MINSUPPLIES 1
            POLLFREQ 5
            POLLFREQALERT 5
            HOSTSYNC 15
            DEADTIME 15
            FINALDELAY 5
          EOT
          mountPath = "/usr/local/etc/nut/upsmon.conf"
        }
      ]
    }),
    yamlencode({
      machine = {
        install = {
          diskSelector = {
            size = "< 1TB"
            type = "nvme"
          }
          extraKernelArgs = [
            "amd_iommu=off",
            "amdgpu.gttsize=122800",
            "amdgpu.vm_fragment_size=8",
            "ttm.pages_limit=31457280",
            "ttm.page_pool_size=15728640"
          ]
        }
      }
    }),
    file("${path.module}/config/volumes-amd-framework.yaml"),
    each.value.usb4_mesh_ip != "" ? yamlencode({
      machine = {
        kernel = {
          modules = [
            { name = "thunderbolt" },
            { name = "thunderbolt-net" }
          ]
        }
        network = {
          interfaces = [
            {
              deviceSelector = {
                busPath = each.value.usb4_bus_path
              }
              dhcp      = false
              mtu       = 65520
              addresses = ["${each.value.usb4_mesh_ip}/32"]
              routes = [
                {
                  network = "${each.value.usb4_peer_ip}/32"
                  metric  = 2048
                }
              ]
            }
          ]
        }
      }
    }) : ""
  ]
}

resource "talos_machine_bootstrap" "this" {
  depends_on = [
    talos_machine_configuration_apply.vms,
    talos_machine_configuration_apply.bare_metal
  ]
  node                 = [for node in local.master_nodes : node.ip][0]
  client_configuration = talos_machine_secrets.this.client_configuration
}

# tflint-ignore: terraform_unused_declarations
data "talos_cluster_health" "this" {
  depends_on = [
    talos_machine_configuration_apply.vms,
    talos_machine_configuration_apply.bare_metal,
    talos_machine_bootstrap.this
  ]
  skip_kubernetes_checks = false
  client_configuration   = data.talos_client_configuration.this.client_configuration
  control_plane_nodes    = [for node in local.master_nodes : node.ip]
  worker_nodes           = [for node in local.worker_nodes : node.ip]
  endpoints              = data.talos_client_configuration.this.endpoints
  timeouts = {
    read = "10m"
  }
}

resource "talos_cluster_kubeconfig" "this" {
  depends_on = [
    talos_machine_bootstrap.this
  ]
  node                 = var.vip
  client_configuration = talos_machine_secrets.this.client_configuration
  timeouts = {
    read = "1m"
  }
}
