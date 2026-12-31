# Revo time tracking (time.0x4c53.net) as a Proxmox LXC.
# The service comes from the private revo-timetracking flake input (services.revo-timetracking);
# TLS terminates on kamino-http-ingress, which forwards to :3000. Setup: docs/kamino-revo.md.

{
  config,
  lib,
  pkgs,
  inputs,
  modulesPath,
  ...
}:

let
  deployKey = ../../secrets/revo-deploy-key.age;
  hasDeployKey = builtins.pathExists deployKey;
in
{
  imports = [
    (modulesPath + "/virtualisation/proxmox-lxc.nix")
    ../../modules/auto-upgrade/auto-upgrade.nix
    ../../modules/nix-cleanup/nix-cleanup.nix
  ];

  custom.autoUpgrade.enable = true;
  custom.autoUpgrade.remoteTrigger.enable = true; # kamino-claude may deploy main now (modules/auto-upgrade)
  custom.nixCleanup.enable = true;
  nix.settings = {
    sandbox = false;
  };
  proxmoxLXC = {
    manageNetwork = false;
    privileged = true;
  };

  networking.hostName = "kamino-revo";
  networking.hostId = "9638f078";

  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

  # API on 127.0.0.1:8000, web app on :3000 (reached by kamino-http-ingress), local PostgreSQL,
  # nightly pg_dump to /var/backup/revo (14 days). Create the login once:
  #   sudo -u revo revo set-password lars
  services.revo-timetracking = {
    enable = true;
    host = "0.0.0.0";
    openFirewall = true;
  };

  # Read-only deploy key for the private revo-timetracking repo, so autoUpgrade can fetch the flake
  # input. Off until secrets/revo-deploy-key.age exists (it needs this host's key as a recipient).
  age.secrets.revo-deploy-key = lib.mkIf hasDeployKey { file = deployKey; };
  programs.ssh.extraConfig = lib.mkIf hasDeployKey ''
    Host github.com
      IdentityFile ${config.age.secrets.revo-deploy-key.path}
      IdentitiesOnly yes
  '';
  # GitHub's published host key (https://api.github.com/meta).
  programs.ssh.knownHosts."github.com".publicKey =
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl";
  warnings = lib.optional (!hasDeployKey) "kamino-revo: secrets/revo-deploy-key.age is missing, autoUpgrade can't fetch the revo input (docs/kamino-revo.md)";

  # ------------------------------------------- prebuilt system for the desk display (hosts/desk-display)
  # The Pi 4 has under 1 GB of RAM: evaluating nix-config on it swapped until it froze (2026-12-07).
  # So this host builds its system every night at 02:30 UTC (with whatever flake.lock is on main
  # then: the GitHub lock update runs hours late at times), and serves it: harmonia signs store paths with desk-cache-signing-key, nginx serves
  # them on :5000 with /desk-display, the newest system's store path. The Pi pulls that (desk-pull).
  # The few aarch64 derivations not in a cache build under emulation: the Proxmox host registers
  # qemu-aarch64 with binfmt (`apt install qemu-user-static binfmt-support`, fixed-binary flag, so
  # it works inside this container without the interpreter in it).
  nix.settings.extra-platforms = [ "aarch64-linux" ];
  # The Pi's vendor kernel and firmware come from this cache; without it the kernel built under
  # emulation (hours). The daemon ignores the flake's nixConfig caches, so they are listed here.
  nix.settings.extra-substituters = [ "https://nixos-raspberrypi.cachix.org" ];
  nix.settings.extra-trusted-public-keys = [
    "nixos-raspberrypi.cachix.org-1:4iMO9LXa8BqhU+Rpg6LQKiGa2lsNh/j2oiYLNOQ5sPI="
  ];
  age.secrets.desk-cache-signing-key.file = ../../secrets/desk-cache-signing-key.age;

  systemd.services.desk-display-build = {
    description = "Build the desk display's system for it to pull";
    path = with pkgs; [ coreutils gnutar xz.bin gzip gitMinimal config.nix.package.out config.programs.ssh.package ];
    environment.HOME = "/root";
    serviceConfig = {
      Type = "oneshot";
      StateDirectory = "desk-display-build";
      StateDirectoryMode = "0755";
      Nice = 10;
    };
    script = ''
      cd /var/lib/desk-display-build
      # the out-link is the GC root that keeps the served system
      nix build --refresh --accept-flake-config --out-link system \
        github:larsschwegmann/nix-config#nixosConfigurations.desk-display.config.system.build.toplevel
      readlink -f system > current.new
      mv current.new current
      echo "built $(cat current)"
    '';
  };
  systemd.timers.desk-display-build = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      # UTC, like this host: before the Pi's 05:30 Berlin pull in winter (04:30 UTC) and summer (03:30)
      OnCalendar = "02:30";
      Persistent = true;
    };
  };

  services.harmonia.cache = {
    enable = true;
    signKeyPaths = [ config.age.secrets.desk-cache-signing-key.path ];
    settings.bind = "127.0.0.1:5001";
  };
  services.nginx = {
    enable = true;
    virtualHosts.desk-cache = {
      listen = [ { addr = "0.0.0.0"; port = 5000; } ];
      locations."= /desk-display".extraConfig = ''
        default_type text/plain;
        alias /var/lib/desk-display-build/current;
      '';
      locations."/".proxyPass = "http://127.0.0.1:5001";
    };
  };
  networking.firewall.allowedTCPPorts = [ 5000 ]; # LAN only: the ingress doesn't forward it

  services.openssh = {
    enable = true;
    openFirewall = true;
    settings = {
      PermitRootLogin = "prohibit-password";
      PasswordAuthentication = false;
    };
  };

  users.users."root".openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJTxrW9jRI2GrxpnAFUfOgz79+exH4zOQYV+Qw9Ge5MM lars@mandalore"
  ];

  environment.systemPackages = with pkgs; [
    vim
    wget
    git
    htop
    tmux
  ];

  system.stateVersion = "25.11";
}
