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
    moonfin.enable = true;
  };

  boot.binfmt.emulatedSystems = [ "aarch64-linux" ];
}
