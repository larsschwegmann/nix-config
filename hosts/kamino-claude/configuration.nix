# Always-on Claude Code box as a Proxmox LXC. A Remote Control server runs as lars in tmux, so
# sessions can be opened from the Claude app on any device; the desktop app can also reach it over
# SSH. Build tools come from each project's flake (direnv), containers from rootless podman, and a
# virtual X display (Xvfb :99) lets browsers run and screenshots be taken. Setup: docs/kamino-claude.md.
#
# This container is the safety boundary for an agent with broad permissions: lars has no sudo, it
# holds no agenix secrets, and its key only reaches the other hosts' deploy trigger (no shell).

{
  config,
  lib,
  pkgs,
  modulesPath,
  ...
}:

let
  display = ":99";
  codeDir = "/home/lars/code";

  # Started by claude-rc.service inside tmux (the server asks questions on first run and shows its
  # QR code there: `tmux attach -t claude`). A login shell, so PATH matches an SSH login. If the
  # server exits (~10 min without network, say), it starts again after a pause.
  claudeRc = pkgs.writeShellScript "claude-rc" ''
    cd ${codeDir}
    while true; do
      ${pkgs.bashInteractive}/bin/bash -lc 'claude remote-control --name kamino-claude'
      echo "claude remote-control exited ($?), restarting in 15 s"
      sleep 15
    done
  '';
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
    experimental-features = [
      "nix-command"
      "flakes"
    ];
  };
  proxmoxLXC = {
    manageNetwork = false;
    privileged = true;
  };

  networking.hostName = "kamino-claude";
  networking.hostId = "c1a0de5e";

  # ------------------------------------------------------------------------------------- user
  users.users.lars = {
    isNormalUser = true;
    description = "Lars (Claude Code)";
    # User services (claude-rc, xvfb) run from boot, without a login.
    linger = true;
    # Rootless podman needs subordinate uid/gid ranges.
    autoSubUidGidRange = true;
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJTxrW9jRI2GrxpnAFUfOgz79+exH4zOQYV+Qw9Ge5MM lars@mandalore"
    ];
  };
  users.users.root.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJTxrW9jRI2GrxpnAFUfOgz79+exH4zOQYV+Qw9Ge5MM lars@mandalore"
  ];

  # The native Claude Code installer puts its launcher in ~/.local/bin and updates itself there.
  environment.localBinInPath = true;

  services.openssh = {
    enable = true;
    openFirewall = true;
    settings = {
      PermitRootLogin = "prohibit-password";
      PasswordAuthentication = false;
    };
  };
  # mosh survives the phone switching networks better than plain SSH.
  programs.mosh.enable = true;

  # ------------------------------------------------------------------------- deploy and secrets
  # lars's own key (~/.ssh/id_ed25519, made on this host) reaches the kamino hosts only through
  # their remote trigger (modules/auto-upgrade): `ssh kamino-revo deploy`, `ssh kamino-revo status`,
  # `ssh kamino-revo logs revo-api 200`. `ssh self deploy` applies this host's own config.
  programs.ssh.extraConfig = ''
    Host kamino-prusalink
      HostName 192.168.36.122
    Host kamino-immich
      HostName 192.168.36.121
    Host kamino-http-ingress
      HostName 192.168.36.123
    Host kamino-hoard-sync
      HostName 192.168.36.210
    Host kamino-revo
      HostName 192.168.36.211
    Host self
      HostName 127.0.0.1
      HostKeyAlias kamino-claude
    Host kamino-* self
      User root
      IdentityFile ~/.ssh/id_ed25519
      IdentitiesOnly yes
      StrictHostKeyChecking accept-new
  '';
  programs.ssh.knownHosts = {
    "github.com".publicKey =
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl";
    # Host keys as in secrets/secrets.nix; the others are learned on first use (accept-new).
    kamino-revo.hostNames = [ "192.168.36.211" ];
    kamino-revo.publicKey =
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFWgGKci5V8DR8ChaIuJBOJ1QE11jA8Hdwqf/Fu0A2mI";
    kamino-hoard-sync.hostNames = [ "192.168.36.210" ];
    kamino-hoard-sync.publicKey =
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKOOI1I9t8Xph4JyolwRA6wfdXesKRQaM8fLss8IHqZL";
    kamino-http-ingress.hostNames = [ "192.168.36.123" ];
    kamino-http-ingress.publicKey =
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIA51CR4/jH7W/MCuI0p4zYaW31tqWuvTejpX9f6ECX/8";
  };

  # 1Password CLI with a service account that only sees the "Claude" vault (docs/kamino-claude.md).
  # The token sits in ~/.config/op/service-account-token (0600); every login shell, so also the
  # Claude server, gets it as OP_SERVICE_ACCOUNT_TOKEN: `op read "op://Claude/<item>/<field>"`,
  # `op run --env-file=.env.op -- <command>`. No unlock, no desktop app.
  nixpkgs.config.allowUnfreePredicate = pkg: builtins.elem (lib.getName pkg) [ "1password-cli" ];
  environment.extraInit = ''
    if [ -r "$HOME/.config/op/service-account-token" ]; then
      OP_SERVICE_ACCOUNT_TOKEN="$(cat "$HOME/.config/op/service-account-token")"
      export OP_SERVICE_ACCOUNT_TOKEN
    fi
  '';

  # --------------------------------------------------------------------------------- dev tools
  # Prebuilt binaries (Claude Code's native build, npm/pip packages with native code, browsers
  # downloaded by Playwright) expect a normal Linux loader and libraries.
  programs.nix-ld = {
    enable = true;
    libraries = with pkgs; [
      stdenv.cc.cc
      zlib
      zstd
      openssl
      curl
      icu
      libuuid
      libxml2
      sqlite
      expat
      # browsers (Playwright's Chromium/Firefox, Electron)
      glib
      nss
      nspr
      dbus
      atk
      at-spi2-atk
      at-spi2-core
      cups
      libdrm
      mesa
      libgbm
      libxkbcommon
      alsa-lib
      pango
      cairo
      gtk3
      fontconfig
      freetype
      libx11
      libxcomposite
      libxdamage
      libxext
      libxfixes
      libxrandr
      libxcb
      libxcursor
      libxi
      libxtst
      libxshmfence
    ];
  };

  # Each project's flake.nix brings its own toolchain: `use flake` in .envrc.
  programs.direnv = {
    enable = true;
    nix-direnv.enable = true;
  };

  programs.git = {
    enable = true;
    config = {
      init.defaultBranch = "main";
      push.autoSetupRemote = true;
      pull.rebase = true;
    };
  };

  environment.systemPackages = with pkgs; [
    # basics
    vim
    wget
    curl
    htop
    tmux
    tree
    file
    unzip
    zip
    jq
    yq-go
    ripgrep
    fd
    gh
    _1password-cli
    git-lfs
    openssh
    rsync
    # toolchains for things without a flake (projects with one use direnv)
    gcc
    gnumake
    cmake
    pkg-config
    nodejs_22
    pnpm
    python3
    uv
    rustup
    go
    nixfmt
    nil
    # containers
    podman-compose
    # display, browser, screenshots
    chromium
    xdotool
    scrot
    imagemagick
    x11vnc
  ];

  # ------------------------------------------------------------------------------- containers
  # Rootless podman: lars runs containers as themself, in their own user namespace.
  # The LXC needs nesting=1, fuse=1 and /dev/net/tun for pasta networking (docs/kamino-claude.md).
  virtualisation.podman = {
    enable = true;
    # `docker` and `docker compose` resolve to podman, for scripts and READMEs that assume Docker.
    dockerCompat = true;
    defaultNetwork.settings.dns_enabled = true;
    autoPrune.enable = true;
  };
  # Short names like `alpine` resolve on Docker Hub.
  virtualisation.containers.registries.settings.unqualified-search-registries = [ "docker.io" ];

  # ---------------------------------------------------------------------------------- display
  # A virtual 1920x1080 X display for headed browsers and screenshots
  # (`scrot /tmp/s.png`, `import -window root /tmp/s.png`). Every shell and service sees it.
  environment.sessionVariables.DISPLAY = display;
  fonts.packages = with pkgs; [
    dejavu_fonts
    noto-fonts
    noto-fonts-cjk-sans
    noto-fonts-color-emoji
    liberation_ttf
  ];

  systemd.user.services.xvfb = {
    description = "Virtual X display ${display}";
    wantedBy = [ "default.target" ];
    serviceConfig = {
      ExecStart = "${pkgs.xorg-server}/bin/Xvfb ${display} -screen 0 1920x1080x24 -nolisten tcp";
      Restart = "on-failure";
    };
  };
  # A window manager, so browser windows get placed and sized like on a desktop.
  systemd.user.services.openbox = {
    description = "Openbox on ${display}";
    wantedBy = [ "default.target" ];
    after = [ "xvfb.service" ];
    requires = [ "xvfb.service" ];
    environment.DISPLAY = display;
    serviceConfig = {
      ExecStart = "${pkgs.openbox}/bin/openbox";
      Restart = "on-failure";
    };
  };
  # Watch the display: `ssh -L 5900:localhost:5900 lars@kamino-claude`, then a VNC client on
  # localhost:5900. Listens on localhost only, so no password; started on demand:
  #   systemctl --user start x11vnc
  systemd.user.services.x11vnc = {
    description = "VNC view of ${display} (localhost only)";
    after = [ "xvfb.service" ];
    requires = [ "xvfb.service" ];
    serviceConfig = {
      ExecStart = "${pkgs.x11vnc}/bin/x11vnc -display ${display} -localhost -forever -shared -nopw -quiet";
      Restart = "on-failure";
    };
  };

  # ----------------------------------------------------------------------- Claude Code server
  # `claude remote-control` in tmux session "claude", from ~/code. Starts with lars's user manager
  # (at boot, through linger) once Claude Code is signed in (`claude auth login`); before that it is
  # skipped. Start it by hand right after signing in: `systemctl --user start claude-rc`, then
  # `tmux attach -t claude` to answer its first-run prompts. A rebuild doesn't restart it (user
  # units aren't restarted on switch), so sessions keep running through autoUpgrade.
  systemd.user.services.claude-rc = {
    description = "Claude Code Remote Control server";
    wantedBy = [ "default.target" ];
    unitConfig.ConditionPathExists = "%h/.claude/.credentials.json";
    after = [
      "network-online.target"
      "openbox.service"
    ];
    wants = [ "openbox.service" ];
    environment.DISPLAY = display;
    serviceConfig = {
      Type = "forking";
      ExecStart = "${pkgs.tmux}/bin/tmux new-session -d -s claude ${claudeRc}";
      ExecStop = "${pkgs.tmux}/bin/tmux kill-session -t claude";
      Restart = "on-failure";
      RestartSec = 30;
    };
  };
  systemd.tmpfiles.rules = [ "d ${codeDir} 0755 lars users -" ];

  system.stateVersion = "26.11";
}
