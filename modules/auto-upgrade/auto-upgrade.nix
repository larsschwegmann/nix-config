{ config, lib, pkgs, ... }:

let
  cfg = config.custom.autoUpgrade;

  # Forced command for the remote trigger keys: the key can run these and nothing else (no shell,
  # no forwarding). `ssh root@<host> deploy` etc.; SSH_ORIGINAL_COMMAND is what the client asked for.
  trigger = pkgs.writeShellScript "upgrade-trigger" ''
    export PATH=${lib.makeBinPath [ pkgs.coreutils pkgs.gnugrep config.systemd.package ]}
    set -f  # no globbing of the client's words
    set -- $SSH_ORIGINAL_COMMAND
    unit=nixos-upgrade.service
    # Not config.networking.hostName: the Proxmox LXC module leaves that empty (Proxmox names the
    # container at runtime), which is also why system.autoUpgrade's flake ref ends in a bare `#`.
    host=$(cat /proc/sys/kernel/hostname)

    last_run() {
      id=$(systemctl show -p InvocationID --value "$unit")
      [ -n "$id" ] && journalctl -o cat --no-pager "_SYSTEMD_INVOCATION_ID=$id" | tail -n "''${1:-40}"
    }

    case "''${1:-}" in
      deploy)
        echo "deploying github:larsschwegmann/nix-config#$host (main)…"
        if systemctl start "$unit"; then result=ok; else result=failed; fi
        last_run 40
        echo "deploy $result: $(readlink -f /run/current-system)"
        [ "$result" = ok ]
        ;;
      status)
        echo "host:     $host"
        echo "system:   $(readlink -f /run/current-system)"
        echo "state:    $(systemctl is-system-running)"
        echo "upgrade:  $(systemctl show -p Result --value "$unit"), last ran $(systemctl show -p ExecMainExitTimestamp --value "$unit")"
        systemctl --failed --no-legend --plain
        ;;
      logs)
        # logs <unit> [lines]: one unit's journal, e.g. `logs revo-api 200`
        name=''${2:-}
        lines=''${3:-100}
        echo "$name" | grep -qE '^[A-Za-z0-9@._-]+$' || { echo "logs: give a unit name"; exit 2; }
        echo "$lines" | grep -qE '^[0-9]{1,5}$' || { echo "logs: lines must be a number"; exit 2; }
        journalctl -u "$name" -n "$lines" --no-pager -o short-iso
        ;;
      *)
        echo "allowed: deploy | status | logs <unit> [lines]"
        exit 2
        ;;
    esac
  '';
in
{
  options.custom.autoUpgrade = {
    enable = lib.mkEnableOption "automatic NixOS upgrades from the flake";

    dates = lib.mkOption {
      type = lib.types.str;
      default = "04:00";
      description = "systemd calendar expression for when to run the upgrade.";
    };

    allowReboot = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Whether to allow automatic reboots after upgrades.";
    };

    randomizedDelaySec = lib.mkOption {
      type = lib.types.str;
      default = "30min";
      description = "Random delay added to the timer to stagger rebuilds across hosts.";
    };

    remoteTrigger = {
      enable = lib.mkEnableOption ''
        SSH keys that can run the upgrade now (what the timer would do: switch to main on GitHub),
        read the host's status and read unit logs, and nothing else. For kamino-claude, so an agent
        can deploy what it pushed without a root shell'';

      keys = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [
          # ~/.ssh/id_ed25519 of lars on kamino-claude (generated there 2026-12-19, never leaves it)
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHWVNOvL0+L4P2lBTc00XkoTw8EvqHMlqU3Xuu39lfKu lars@kamino-claude"
        ];
        description = "Public keys allowed to use the trigger (as root, restricted to the forced command).";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    system.autoUpgrade = {
      enable = true;
      flake = "github:larsschwegmann/nix-config#${config.networking.hostName}";
      dates = cfg.dates;
      allowReboot = cfg.allowReboot;
      randomizedDelaySec = cfg.randomizedDelaySec;
    };

    # 26.05 replaced dbus-daemon with dbus-broker, and switching between them live hangs at "reload
    # dbus-broker". NixOS's own check for that (system.switch.inhibitors) lets hosts on 25.11 or older
    # through, because their running system has no switch-inhibitors file to compare with. So refuse here:
    # the new system is already the boot default by then, and a reboot finishes the upgrade.
    system.preSwitchChecks.rebootFromBefore2605 = lib.mkIf (lib.versionAtLeast lib.trivial.release "26.05") ''
      case "''${2-}" in
        switch|test)
          if [ -e /run/current-system ] && [ ! -e /run/current-system/switch-inhibitors ]; then
            echo "The running system is older than NixOS 26.05: reboot into this one instead of switching (dbus-broker)."
            exit 1
          fi
          ;;
      esac
    '';

    users.users.root.openssh.authorizedKeys.keys = lib.mkIf cfg.remoteTrigger.enable (
      map (key: ''restrict,command="${trigger}" ${key}'') cfg.remoteTrigger.keys
    );
  };
}
