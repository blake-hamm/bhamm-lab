{
  system = "aarch64-linux";

  deploy = {
    tags = [ "pi-display" "sbc" "kiosk" "display" ];
    # Static address on the metal VLAN. The end0 DHCP lease is a bench-only
    # recovery path, not a deploy target.
    targetHost = "10.0.20.22";
    targetPort = 4185;
    targetUser = "bhamm";
    # Build aarch64 natively on the Pi instead of under binfmt/QEMU on the
    # x86_64 laptop; cache hits are still fetched on the Pi.
    buildOnTarget = true;
  };

  imports = [
    ./hardware.nix
    ./config.nix
  ];
}
