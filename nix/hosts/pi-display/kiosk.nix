# On-panel kiosk session for the Pi 5 Touch Display 2 host: greetd -> labwc ->
# Brave, the kiosk user it runs as, and the browser policy that pins it.
{ pkgs, ... }:

let
  displayUrl = "http://127.0.0.1:8080/";
  kioskUser = "kiosk";

  # labwc execs ~/.config/labwc/autostart after it has read its configuration.
  # The activation script leaves ~/.config root-owned and Brave resolves both
  # DIR_USER_DATA and its crash database from the default config dir, so point
  # XDG_CONFIG_HOME at a writable one (an explicit data dir is not enough).
  autostart = pkgs.writeShellScript "labwc-autostart" ''
    export HOME="/home/${kioskUser}"
    export XDG_CONFIG_HOME="/var/lib/brave-kiosk"
    exec ${pkgs.brave}/bin/brave \
      --kiosk ${displayUrl} \
      --no-first-run \
      --no-default-browser-check \
      --disable-session-crashed-bubble \
      --disable-pinch \
      --overscroll-history-navigation=0 \
      --ozone-platform=wayland
  '';

  # The DSI panel's card reports its connector connected while the panel is
  # dark, and wlroots gives it layout origin, so every kiosk window mapped onto
  # the invisible panel at session start. DRM card numbering is not stable
  # across boots on this Pi (one cold boot put drm-rp1-dsi on card0 and vc4 on
  # card1, so pinning an index sent every window to the dead panel and froze
  # HDMI at the last console frame). Resolve the vc4/HDMI card by its driver at
  # session start instead. REMOVE this whole wrapper when the DSI panel is
  # fixed.
  labwcSession = pkgs.writeShellScript "labwc-hdmi-only" ''
    vc4Card=""
    for d in /dev/dri/card[0-9]*; do
      driver=$(basename "$(readlink -f "/sys/class/drm/$(basename "$d")/device/driver")")
      if [ "$driver" = "vc4-drm" ]; then
        vc4Card="$d"
        break
      fi
    done
    # last-known vc4 index as a fallback so greetd still starts a session
    export WLR_DRM_DEVICES="''${vc4Card:-/dev/dri/card1}"
    exec ${pkgs.labwc}/bin/labwc
  '';

  # On-screen keyboard on demand: wvkbd is installed but never started
  # automatically, so it cannot cover the test page.
  kioskKeyboard = pkgs.writeShellScriptBin "kiosk-keyboard" ''
    export XDG_RUNTIME_DIR="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
    export WAYLAND_DISPLAY="''${WAYLAND_DISPLAY:-wayland-0}"
    exec ${pkgs.wvkbd}/bin/wvkbd-mobintl "$@"
  '';
in
{
  users.users.${kioskUser} = {
    isNormalUser = true;
    home = "/home/${kioskUser}";
    createHome = true;
    extraGroups = [ "video" "render" "input" ];
  };

  # greetd exits 1 with "default_session contains no command" and gets
  # restarted every 5s if only initial_session is set, so both tables carry the
  # same labwc command. initial_session is the autologin path.
  services.greetd = {
    enable = true;
    settings = {
      default_session = {
        command = labwcSession;
        user = kioskUser;
      };
      initial_session = {
        command = labwcSession;
        user = kioskUser;
      };
    };
  };

  # Restart the session whenever it dies: greetd re-runs initial_session.
  systemd.services.greetd.serviceConfig = {
    Restart = "always";
    RestartSec = 5;
  };

  system.activationScripts.piDisplayKioskAutostart = ''
    install -m 0755 -o ${kioskUser} -g users ${autostart} /home/${kioskUser}/.config/labwc/autostart
  '';

  # tmpfiles' `d` adjusts mode/ownership of dirs that already exist, which
  # repairs the root-owned ~/.config on the next apply; a plain `install` with
  # -d never does (coreutils gives parents of -d the default attributes).
  systemd.tmpfiles.rules = [
    "d /home/${kioskUser} 0755 ${kioskUser} users -"
    "d /home/${kioskUser}/.config 0755 ${kioskUser} users -"
    "d /home/${kioskUser}/.config/labwc 0755 ${kioskUser} users -"
    "d /var/lib/brave-kiosk 0700 ${kioskUser} users -"
  ];

  # Managed policy: Brave reads every JSON file under this directory.
  environment.etc."brave/policies/managed/kiosk.json".source = ./policies.json;

  environment.variables = {
    # labwc (wlroots) has no hide-cursor option; a 1px cursor theme is the
    # compositor-level workaround. With no pointer hardware attached the cursor
    # is not drawn at all.
    XCURSOR_SIZE = "1";
    NIXOS_OZONE_WL = "1";
  };

  environment.systemPackages = with pkgs; [
    brave
    # decompile /boot/firmware/overlays/*.dtbo when the overlay ABI is in doubt
    pkgs.dtc
    # i2cdetect: probe the panel power MCU (0x45) and goodix touch (0x5d)
    pkgs.i2c-tools
    kioskKeyboard
    labwc
    # KMS-level pixel push for the DSI card (compositors cannot target rp1
    # with nixpkgs Mesa; modetest is the only way to exercise the pipe)
    (pkgs.libdrm.tests)
    libinput
    # The panel's DSI output reports connected while dead; wlr-randr lets the
    # session be steered to a working output from ssh.
    wlr-randr
    wvkbd
  ];
}
