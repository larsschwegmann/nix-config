# GangGang Events (ganggang.0x4c53.net) as a Proxmox LXC on NixOS 26.11 (nixpkgs-2611 input):
# Telegram bot, Mini App and iCal feed.
# The service comes from the private ganggang-events flake input (services.ganggang-events);
# TLS terminates on kamino-http-ingress, which forwards to :3000. Setup: docs/kamino-ganggang.md.

{
  config,
  lib,
  pkgs,
  modulesPath,
  ...
}:

let
  deployKey = ../../secrets/ganggang-deploy-key.age;
  hasDeployKey = builtins.pathExists deployKey;
  botToken = ../../secrets/ganggang-bot-token.age;
  hasBotToken = builtins.pathExists botToken;
  openrouterKey = ../../secrets/ganggang-openrouter-key.age;
  hasOpenrouterKey = builtins.pathExists openrouterKey;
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

  networking.hostName = "kamino-ganggang";
  networking.hostId = "6a9e21c4";

  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

  # Bot (Telegram long polling, no open port needed), API on 127.0.0.1:8000, Mini App on :3000
  # (reached by kamino-http-ingress, public: Telegram clients and Google Calendar load it from the
  # internet), local PostgreSQL, nightly pg_dump to /var/backup/ganggang (14 days).
  # Feedback members send to the bot: `sudo -u ganggang ganggang feedback`.
  # Off until the bot token secret exists (it needs this host's key as a recipient).
  age.secrets.ganggang-bot-token = lib.mkIf hasBotToken { file = botToken; };
  # Event detection in group chats (each group switches it on in the app): the bge-m3 classifier
  # (~1.7 GB RAM while a group uses it, so the LXC has 8 GB) and OpenRouter, free models first.
  age.secrets.ganggang-openrouter-key = lib.mkIf hasOpenrouterKey { file = openrouterKey; };
  services.ganggang-events = {
    enable = hasBotToken;
    publicUrl = "https://ganggang.0x4c53.net";
    botTokenFile = config.age.secrets.ganggang-bot-token.path;
    ownerTelegramIds = [ 849873958 ]; # Lars: may add the bot to groups
    detection.openrouterKeyFile = lib.mkIf hasOpenrouterKey config.age.secrets.ganggang-openrouter-key.path;
    host = "0.0.0.0";
    openFirewall = true;
  };

  # Read-only deploy key for the private ganggang-events repo, so autoUpgrade can fetch the flake
  # input. Off until secrets/ganggang-deploy-key.age exists.
  age.secrets.ganggang-deploy-key = lib.mkIf hasDeployKey { file = deployKey; };
  programs.ssh.extraConfig = lib.mkIf hasDeployKey ''
    Host github.com
      IdentityFile ${config.age.secrets.ganggang-deploy-key.path}
      IdentitiesOnly yes
  '';
  # GitHub's published host key (https://api.github.com/meta).
  programs.ssh.knownHosts."github.com".publicKey =
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl";
  warnings =
    lib.optional (!hasDeployKey) "kamino-ganggang: secrets/ganggang-deploy-key.age is missing, autoUpgrade can't fetch the ganggang-events input (docs/kamino-ganggang.md)"
    ++ lib.optional (!hasBotToken) "kamino-ganggang: secrets/ganggang-bot-token.age is missing, GangGang Events is off (docs/kamino-ganggang.md)";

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

  system.stateVersion = "26.11";
}
