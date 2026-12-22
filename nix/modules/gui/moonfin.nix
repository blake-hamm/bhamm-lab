{ config, lib, inputs, shared, pkgs, ... }:

{
  options.cfg.moonfin.enable = lib.mkOption {
    type = lib.types.bool;
    default = false;
    description = "Enable Moonfin desktop client";
  };

  config = lib.mkIf config.cfg.moonfin.enable {
    # Moonfin 3.2.0's pub lock was resolved on Flutter 3.47; the nixpkgs rev
    # moonfin-flake builds against ships Flutter 3.50, whose SDK pubspec adds a
    # `listen` dependency absent from that lock and breaks the package graph.
    # Build with flutter347 until moonfin-flake pins it upstream.
    home-manager.users.${shared.username} = {
      home.packages =
        let
          nixpkgs = inputs.moonfin.inputs.nixpkgs.legacyPackages.${pkgs.stdenv.hostPlatform.system};
        in
        [
          # The flake's moonfin derivation lacks native build inputs and
          # libraries the media_kit Linux plugin needs: wayland-scanner to
          # generate Wayland protocol code at build time, plus the GTK, epoxy,
          # EGL, Wayland, and libsecret libraries it compiles and links against.
          # Take them from the flake's own pinned nixpkgs so the whole build
          # stays on that pin.
          ((inputs.moonfin.packages.${pkgs.stdenv.hostPlatform.system}.default.override {
            flutter =
              inputs.moonfin.inputs.nixpkgs.legacyPackages.${pkgs.stdenv.hostPlatform.system}.flutter347;
          }).overrideAttrs (old: with nixpkgs; {
            nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ [ wayland-scanner ];
            buildInputs = (old.buildInputs or [ ]) ++ [ gtk3 libepoxy libsecret wayland libGL ];
          }))
        ];
    };
  };
}
