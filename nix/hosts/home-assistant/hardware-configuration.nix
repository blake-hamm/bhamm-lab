# Hardware configuration for the Home Assistant VM (same shape as
# nix/hosts/garage/hardware-configuration.nix).
{ config, lib, pkgs, modulesPath, ... }:

{
  imports =
    [
      (modulesPath + "/profiles/qemu-guest.nix")
    ];

  boot.initrd.availableKernelModules = [ "uhci_hcd" "ehci_pci" "ahci" "virtio_pci" "virtio_scsi" "sd_mod" "sr_mod" ];
  boot.initrd.kernelModules = [ ];
  boot.kernelModules = [ "kvm-amd" ];
  boot.extraModulePackages = [ ];

  # The Proxmox raw image (nix/hosts/proxmox-image) labels its filesystems
  # nixos and ESP, so the VM resolves its disks by label from first boot --
  # a by-uuid device is unknowable before the VM exists. Grow the root
  # partition/filesystem to the 20G boot disk on first boot.
  boot.growPartition = true;

  fileSystems."/" =
    {
      device = "/dev/disk/by-label/nixos";
      fsType = "ext4";
      autoResize = true;
    };

  fileSystems."/boot" =
    {
      device = "/dev/disk/by-label/ESP";
      fsType = "vfat";
      options = [ "fmask=0022" "dmask=0022" ];
    };

  swapDevices = [ ];

  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
}
