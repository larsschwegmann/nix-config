# Desk display: Raspberry Pi 4 + Waveshare 8.8" DSI touch panel (480×1920, shown as 1920×480)
# behind the keyboard, running the Timetracking /display page in a kiosk, driven by a CrowPanel knob.
# The kiosk, deskd and secret provisioning come from the revo flake (services.revo-desk-display,
# nix/desk-display.nix); this file is the board. Build and flash: desk/README.md in revo-timetracking.
#
# Built with nvmd/nixos-raspberrypi (vendor kernel + config.txt), on its own nixpkgs (26.05) so
# the kernel comes from its binary cache. It must never join the work network: Wi-Fi only, home SSID.
{
  config,
  lib,
  pkgs,
  inputs,
  nixos-raspberrypi,
  ...
}:

{
  imports = with nixos-raspberrypi.nixosModules; [
    raspberry-pi-4.base
    sd-image
    ../../modules/nix-cleanup/nix-cleanup.nix
  ];

  networking.hostName = "desk-display";

  # "kernel": the firmware boots the kernel directly, so config.txt overlays apply (U-Boot would
  # load its own device tree and drop them).
  boot.loader.raspberry-pi.bootloader = "kernel";

  hardware.raspberry-pi.config.all = {
    dt-overlays = {
      vc4-kms-v3d.enable = true;
      disable-bt.enable = true; # no Bluetooth needed (and less power on the monitor's USB-C port)
    };
    options = {
      # no rainbow square, no boot delay
      disable_splash = { enable = true; value = 1; };
      boot_delay = { enable = true; value = 0; };
    };
  };

  # The panel overlay must come after vc4-kms-v3d (Waveshare's order); dt-overlays renders
  # alphabetically, so it goes here. Panel + Goodix touch on the DSI1 port (the Pi 4's display port).
  #
  # Power button (enclosure, hardware/desk-display/README.md in revo-timetracking): a momentary
  # button from GPIO3 (pin 5) to GND (pin 6) shuts down; the same button wakes a halted Pi
  # (firmware, needs the EEPROM's POWER_OFF_ON_HALT=0, the default). The button's LED ring hangs
  # on GPIO26 (pin 37) through an NPN transistor: gpio-led with default-on lights it once the kernel
  # is up, and leds-gpio turns it off at the end of shutdown. Not gpio-poweroff: it keeps the
  # firmware from halting normally, so the button could no longer wake the Pi.
  # GPIO2/3 are I2C-1: keep that bus off.
  hardware.raspberry-pi.extra-config = ''
    [all]
    dtoverlay=vc4-kms-dsi-waveshare-panel,8_8_inch
    dtoverlay=gpio-shutdown
    dtoverlay=gpio-led,gpio=26,label=power-ring,trigger=default-on
  '';

  # Rotated to landscape in the kiosk (wlr-randr); touch follows through a libinput calibration
  # matrix derived from the transform. If the picture is upside down, use "270".
  services.revo-desk-display.enable = true;
  services.revo-desk-display.transform = "90";

  networking.networkmanager.enable = false;
  networking.firewall.allowedTCPPorts = [ 22 ];
  time.timeZone = "Europe/Berlin";
  i18n.defaultLocale = "en_US.UTF-8";
  console.keyMap = "us";

  # Updates: not custom.autoUpgrade. Evaluating nix-config needs more memory than the Pi has (it
  # swapped until it froze, 2026-12-07), so kamino-revo builds this system every night at 02:30 UTC
  # (desk-display-build there) and serves it signed; desk-pull fetches it at 05:30 and reboots into it. By hand:
  # `systemctl start desk-pull` (after `systemctl start desk-display-build` on kamino-revo).
  nix.settings.extra-trusted-public-keys = [ "kamino-revo-desk-1:h8feqgzNZXbIHxy8sR1xDeFtuH+mYJZmH7lObynL6LU=" ];
  systemd.services.desk-pull = {
    description = "Boot into the system kamino-revo built for this Pi";
    path = with pkgs; [ coreutils curl systemd config.nix.package.out ];
    # a new generation must not stop this unit halfway (as nixos-upgrade)
    restartIfChanged = false;
    unitConfig.X-StopOnRemoval = false;
    serviceConfig.Type = "oneshot";
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    script = ''
      cache=http://192.168.36.211:5000 # kamino-revo
      # Wi-Fi may still be coming up (the first run right after a boot failed to connect)
      p=$(curl -fsS --max-time 30 --retry 10 --retry-delay 30 --retry-all-errors "$cache/desk-display")
      case "$p" in
        /nix/store/*-nixos-system-desk-display-*) ;;
        *) echo "unexpected system path: $p"; exit 1 ;;
      esac
      if [ "$p" = "$(readlink -f /nix/var/nix/profiles/system)" ]; then
        echo "up to date: $p"; exit 0
      fi
      # only paths signed by kamino-revo (or the usual caches) are accepted
      nix-store --realise "$p" --option extra-substituters "$cache" >/dev/null
      nix-env -p /nix/var/nix/profiles/system --set "$p"
      # boot + reboot, not switch: config.txt changes need a reboot, and a live switch started
      # getty@tty1, which stopped the kiosk (cage-tty1 conflicts with it)
      "$p/bin/switch-to-configuration" boot
      echo "rebooting into $p"
      systemctl reboot
    '';
  };
  systemd.timers.desk-pull = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "05:30";
      # not Persistent: a run missed while off would reboot the Pi right after it came up, in use
      Persistent = false;
    };
  };
  # 1 GB on the SD card behind zram (which has the higher priority), for peaks like a Nix build.
  swapDevices = [ { device = "/var/lib/swapfile"; size = 1024; } ];

  custom.nixCleanup.enable = true;
  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  # Small SD card and a slow CPU: keep few generations.
  boot.loader.raspberry-pi.configurationLimit = 3;

  services.openssh = {
    enable = true;
    settings = {
      PermitRootLogin = "prohibit-password";
      PasswordAuthentication = false;
    };
  };
  users.users.root.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJTxrW9jRI2GrxpnAFUfOgz79+exH4zOQYV+Qw9Ge5MM lars@mandalore"
  ];
  services.avahi = {
    enable = true; # desk-display.local
    nssmdns4 = true;
    publish = { enable = true; addresses = true; };
  };

  environment.systemPackages = with pkgs; [
    vim
    htop
    git
    raspberrypi-utils # vcgencmd get_throttled
  ];

  system.stateVersion = "26.05";
}
