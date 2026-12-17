{
  system = "x86_64-linux";

  deploy = {
    tags = [ "framework" "local" "desktop" ];
    targetHost = "localhost";
    allowLocalDeployment = true;
  };

  imports = [
    ./disko.nix
    ./hardware-configuration.nix
    ./../../profiles/desktop.nix
  ];

  cfg = {
    # Machine-specific settings
    framework.enable = true;
    uhk.enable = true;
    wireguard.enable = true;
    backups.enable = true;
    backups.target = "rgw";
    cephfs.enable = true;
  };

  # Colmena ignores the flake's nixConfig (colmena#88), so the daemon must
  # trust the nvmd vendor-kernel cache explicitly.
  nix.settings = {
    substituters = [ "https://nixos-raspberrypi.cachix.org" ];
    trusted-public-keys = [
      "nixos-raspberrypi.cachix.org-1:4iMO9LXa8BqhU+Rpg6LQKiGa2lsNh/j2oiYLNOQ5sPI="
    ];
  };

  boot.binfmt.emulatedSystems = [ "aarch64-linux" ];
}
