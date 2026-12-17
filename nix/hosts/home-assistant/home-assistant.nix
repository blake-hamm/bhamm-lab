# nix/hosts/home-assistant/home-assistant.nix
{ ... }:

{
  # Phase 1: the bare Home Assistant service. The lovelace dashboard, custom
  # components and integrations are phase 2.
  services.home-assistant = {
    enable = true;
    openFirewall = true;
    config = {
      default_config = { };
      homeassistant = {
        name = "Home";
      };
    };
  };

  # NIC 2: VLAN 30 (Kubernetes/Prometheus)
  # Proxmox handles VLAN tagging transparently via a second virtio NIC.
  networking.interfaces."eth1" = {
    mtu = 9000;
    ipv4.addresses = [{ address = "10.0.30.22"; prefixLength = 24; }];
  };

  # NIC 1: VLAN 20 (Storage/Services)
  # eth0 is configured via cfg.networking.static in default.nix,
  # but MTU must be set explicitly here to match Proxmox jumbo frames.
  networking.interfaces."eth0".mtu = 9000;

  # 10GbE / jumbo frame TCP tuning (mirrors Talos node sysctls)
  boot.kernel.sysctl = {
    "net.core.default_qdisc" = "fq";
    "net.core.rmem_max" = 67108864;
    "net.core.wmem_max" = 67108864;
    "net.core.netdev_max_backlog" = 30000;
    "net.ipv4.tcp_congestion_control" = "cubic";
    "net.ipv4.tcp_fastopen" = 3;
    "net.ipv4.tcp_mtu_probing" = 1;
    "net.ipv4.tcp_rmem" = "4096 65536 67108864";
    "net.ipv4.tcp_wmem" = "4096 65536 67108864";
    "net.ipv4.tcp_window_scaling" = 1;
  };
}
