{
  system = "x86_64-linux";

  deploy = {
    tags = [ "home-assistant" "server" ];
    targetHost = "10.0.20.23";
  };

  imports = [
    ./hardware-configuration.nix
    ./home-assistant.nix
    ./../../profiles/server.nix
  ];

  cfg = {
    networking = {
      static = {
        interface = "eth0";
        address = "10.0.20.23";
        gateway = "10.0.20.2";
        nameservers = [ "10.0.9.2" ];
      };
    };
    backups.enable = true;
    backups.target = "rgw";
    backups.paths = [ "/var/lib/hass" ];
    backups.exclude = [ ];
  };

  # Disable cloud-init after first boot (Proxmox metadata already applied)
  services.cloud-init.enable = false;
  services.cloud-init.network.enable = false;

  # Remove stale cloud-init network configs for both interfaces
  systemd.tmpfiles.rules = [
    "R /etc/systemd/network/10-cloud-init-eth0.network - - - -"
    "R /etc/systemd/network/10-cloud-init-eth1.network - - - -"
  ];

  # Keep virtio NIC named eth0 (matches cfg.networking.static.interface)
  networking.usePredictableInterfaceNames = false;

  # QEMU guest agent for Proxmox IP reporting and shutdown integration
  services.qemuGuest.enable = true;

  # The base profile enables systemd-boot by default, but this VM was
  # provisioned with GRUB (EFI, nodev). Keep GRUB to avoid bootloader conflicts.
  boot.loader.systemd-boot.enable = false;
  boot.loader.efi.canTouchEfiVariables = false;
  boot.loader.grub = {
    enable = true;
    device = "nodev";
    efiSupport = true;
    efiInstallAsRemovable = true;
  };

  # Enable periodic TRIM for consumer SSD longevity
  services.fstrim.enable = true;
}
