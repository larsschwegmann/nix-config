# kamino-claude: always-on Claude Code

A Claude Code Remote Control server runs as `lars` from `~/code`, in tmux session `claude`
(user service `claude-rc`). Open its sessions from the Claude app on any device (phone, laptop,
claude.ai/code): it connects out over HTTPS, so no port is opened. From the desktop app, the host
also works as an SSH environment (`lars@192.168.36.215`).

What's on it (`hosts/kamino-claude/configuration.nix`, NixOS 26.11 from the `nixpkgs-2611` input while the other hosts stay on 25.11):

- **Build tools**: a base set (git, gh, gcc/make/cmake, node 22 + pnpm, python + uv, rustup, go),
  plus direnv with nix-direnv. A project with a `flake.nix` gets its toolchain from `use flake`
  in `.envrc`. nix-ld lets prebuilt binaries run (Claude Code itself, npm/pip native modules,
  Playwright's browsers).
- **Containers**: rootless podman for `lars`. `docker` / `docker compose` are aliases for it.
- **Display**: Xvfb on `:99` (1920x1080) with openbox. `DISPLAY` is set everywhere, so Chromium can
  run headed and `scrot /tmp/shot.png` takes a screenshot Claude can read and send in the chat.
- **Safety**: `lars` has no sudo and the host holds no agenix secrets. Its credentials are its
  own and revocable one by one: an SSH key made on the box, a GitHub token (step 5), and a 1Password
  service account that only sees the "Claude" vault (step 9). Your personal keys and vaults never
  reach it.
- **Deploying**: the box's key can't open a shell anywhere. On the kamino hosts it can only run a
  forced command (`custom.autoUpgrade.remoteTrigger`, modules/auto-upgrade): `deploy` (what the
  04:00 auto-upgrade does, now: switch to main on GitHub), `status`, and `logs <unit> [lines]`.
  So the loop is: change, push to main, `ssh kamino-revo deploy`, check. `ssh self deploy`
  applies this host's own config. Revoke: drop the key from `remoteTrigger.keys`.
  Right after a push, GitHub can serve the old main for about a minute: if `deploy` reports the
  previous system, wait and run it again.

## First-time setup

1. **LXC.** On the Proxmox host (root@192.168.36.254). `fuse=1` is for podman's overlay storage,
   `nesting=1` for its user namespaces (and Chromium's sandbox), `/dev/net/tun` for rootless
   container networking (pasta: "Failed to set up tap device" without it).

   ```bash
   pct create 215 local:vztmpl/nixos-image-lxc-proxmox-25.05pre-git-x86_64-linux.tar.xz \
     --hostname kamino-claude --ostype nixos --unprivileged 0 --features nesting=1,fuse=1 \
     --cores 8 --memory 16384 --swap 4096 --rootfs local-zfs:96 \
     --net0 name=eth0,bridge=vmbr0,ip=192.168.36.215/24,gw=192.168.36.1,type=veth \
     --dev0 path=/dev/net/tun \
     --onboot 1 --ssh-public-keys <your key>.pub --cmode console
   pct start 215
   ```

2. **Push** this config to `main`.

3. **First switch.** The LXC template has no git, so the first rebuild gets it from nixpkgs:

   ```bash
   ssh root@192.168.36.215
   export NIX_CONFIG="experimental-features = nix-command flakes"
   nix shell nixpkgs#git nixpkgs#nixos-rebuild \
     -c nixos-rebuild switch --flake github:larsschwegmann/nix-config#kamino-claude
   ```

   The switch from the old template hangs at "reload dbus-broker" (26.11 replaces dbus-daemon
   with dbus-broker). By then the new system is installed, so restart the container:
   `pct reboot 215` on the Proxmox host (done 2026-12-19).

   From then on `autoUpgrade` rebuilds it at 04:00. That doesn't restart the Claude server:
   NixOS doesn't restart user services on switch.

4. **Claude Code**, as `lars` (`ssh lars@192.168.36.215`):

   ```bash
   curl -fsSL https://claude.ai/install.sh | bash   # ~/.local/bin/claude, updates itself
   claude auth login                                # claude.ai account, not an API key
   ```

   `claude auth login` prints a URL: open it on any device, sign in, and paste the code it shows
   back into the terminal. The login is kept in `~/.claude/.credentials.json`.

   Remote Control needs this full claude.ai login. `claude setup-token` /
   `CLAUDE_CODE_OAUTH_TOKEN` don't work for it, and neither does `ANTHROPIC_API_KEY`.

5. **GitHub.** Give the box its own credential so it can be revoked on its own. Either a
   fine-grained token for the repos it should work on:

   ```bash
   gh auth login    # GitHub.com → HTTPS → paste token
   gh auth setup-git
   ```

   or an SSH key of its own (`ssh-keygen -t ed25519 -C kamino-claude`, added in GitHub settings).
   Then set the commit identity:

   ```bash
   git config --global user.name "Lars Schwegmann"
   git config --global user.email "schwegmannlars@gmail.com"
   ```

   Clone projects into `~/code`.

6. **Start the server once by hand**, to answer the first-run prompts (enable Remote Control, trust
   `~/code`):

   ```bash
   cd ~/code && claude remote-control --name kamino-claude
   ```

   Accept both, check the session shows up in the Claude app, then Ctrl+C.

7. **Start the service.** It starts by itself at boot once you're signed in; the first time:

   ```bash
   systemctl --user start claude-rc
   tmux attach -t claude    # watch it; detach with Ctrl+B D; spacebar shows the QR code
   ```

8. **Browser tools for Claude** (optional). Playwright MCP with the system Chromium, on the
   virtual display:

   ```bash
   claude mcp add --scope user playwright -- npx -y @playwright/mcp@latest \
     --executable-path /run/current-system/sw/bin/chromium
   ```

9. **1Password, a vault for Claude only.** In 1Password (web or app):
   1. Create a vault named `Claude`. Put in only what the agent may read (dev API keys, test
      logins); never copy personal SSH keys or cards there.
   2. Developer → Service Accounts → new service account with read access to `Claude` only
      (service accounts can't be given your Private vault).
   3. On the box, paste the token (it is shown once):

      ```bash
      mkdir -p ~/.config/op && install -m 600 /dev/stdin ~/.config/op/service-account-token
      # paste, then Ctrl+D
      ```

   New logins and the Claude server (after `systemctl --user restart claude-rc`) then have
   `OP_SERVICE_ACCOUNT_TOKEN`. Check with `op vault list`. Revoke the service account in
   1Password to cut access off.

## Day to day

- **New session from a phone**: Claude app → Code → the `kamino-claude` server. Sessions share
  `~/code`. Use `claude remote-control --spawn worktree` inside a repo for a worktree per session.
- **See the display**: `ssh -L 5900:localhost:5900 lars@192.168.36.215`, then
  `systemctl --user start x11vnc` on the host, and a VNC client (macOS: Finder → Go → Connect to
  Server → `vnc://localhost:5900`).
- **Containers**: `podman run --rm -it alpine`, `podman compose up`. If podman complains about
  overlay storage, check that the LXC has `fuse=1` (`pct config 215`).
- **Restart the server**: `systemctl --user restart claude-rc`. Sessions it served can be resumed
  for about four hours (`claude remote-control --continue` in `~/code`).
- **Not here**: Xcode, the iOS simulator and anything else macOS-only still need the Mac.
