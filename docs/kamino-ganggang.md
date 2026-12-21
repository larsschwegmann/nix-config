# kamino-ganggang: GangGang Events

`ganggang.0x4c53.net` → Traefik on kamino-http-ingress → `192.168.36.212:3000` (Next.js Mini App,
which proxies `/api/*` and `/cal/*` to the FastAPI server on 127.0.0.1:8000). The Telegram bot runs
in the API process with long polling, so it needs no open port. Local PostgreSQL, nightly
`pg_dump` to `/var/backup/ganggang` (14 days). The service is `services.ganggang-events` from the
private `larsschwegmann/ganggang-events` flake (`nix/module.nix` there lists the options).
The host runs NixOS 26.11 (the `nixpkgs-2611` input, like kamino-claude); the `ganggang` input follows it.

Unlike revo, this one is **public**: the friends' Telegram apps load the Mini App from the internet
and Google Calendar fetches the iCal feed. Everything behind it needs Telegram-signed initData or a
secret calendar token.

## First-time setup

Order matters: CI's nightly `nix flake update` fetches the ganggang input, so `GANGGANG_DEPLOY_KEY`
must exist before this branch reaches `main`.

1. **DNS.** Done on 2026-12-21: A record `ganggang.0x4c53.net` → `91.107.225.201` (cloudgw) at
   Cloudflare, DNS only like `time` (`cf dns records list -z 0x4c53.net --name ganggang.0x4c53.net`).
   The ingress's unbound answers with 192.168.36.123 on the LAN.

2. **LXC.** On the Proxmox host (root@192.168.36.254):

   ```bash
   pct create 216 local:vztmpl/nixos-image-lxc-proxmox-25.05pre-git-x86_64-linux.tar.xz \
     --hostname kamino-ganggang --ostype nixos --unprivileged 0 --features nesting=1 \
     --cores 2 --memory 4096 --swap 2048 --rootfs local-zfs:24 \
     --net0 name=eth0,bridge=vmbr0,ip=192.168.36.212/24,gw=192.168.36.1,type=veth \
     --onboot 1 --ssh-public-keys <your key>.pub --cmode console
   pct start 216
   ```

3. **Host key → secrets.nix.**

   ```bash
   ssh-keyscan -t ed25519 192.168.36.212
   ```

   Put it into the `kamino-ganggang = "ssh-ed25519 … root@kamino-ganggang";` line in
   `secrets/secrets.nix` and uncomment the two `ganggang-*.age` lines.

4. **Deploy key.** The comment must be the repo URL (CI routes the key by it).

   ```bash
   ssh-keygen -t ed25519 -N "" -C "git@github.com:larsschwegmann/ganggang-events.git" -f /tmp/ganggang-deploy-key
   gh repo deploy-key add /tmp/ganggang-deploy-key.pub -R larsschwegmann/ganggang-events -t "kamino-ganggang + nix-config CI"
   scripts/encrypt-secret.sh ganggang-deploy-key < /tmp/ganggang-deploy-key
   gh secret set GANGGANG_DEPLOY_KEY -R larsschwegmann/nix-config < /tmp/ganggang-deploy-key
   rm /tmp/ganggang-deploy-key /tmp/ganggang-deploy-key.pub
   ```

5. **Bot token.** From @BotFather (`/mybots` → the bot → API Token). Typed in, not echoed:

   ```bash
   read -rs TOKEN && printf %s "$TOKEN" | scripts/encrypt-secret.sh ganggang-bot-token; unset TOKEN
   ```

   With both `.age` files present the host config turns the deploy key and the service on by
   itself (the two evaluation warnings disappear).

6. **Lock and push.** `nix flake lock` (adds the `ganggang` input to `flake.lock`; needs your
   GitHub access to the private repo), then merge this branch to `main` and push.

7. **First switch.** As for kamino-revo: the deploy key is only decrypted by agenix after the first
   switch, and the LXC template has no git. Let the host decrypt it once with its own host key:

   ```bash
   scp secrets/ganggang-deploy-key.age root@192.168.36.212:
   ssh root@192.168.36.212
   export NIX_CONFIG="experimental-features = nix-command flakes"
   nix run nixpkgs#age -- -d -i /etc/ssh/ssh_host_ed25519_key -o ~/ganggang-deploy-key ~/ganggang-deploy-key.age
   chmod 600 ~/ganggang-deploy-key && rm ~/ganggang-deploy-key.age
   printf 'Host github.com\n  IdentityFile /root/ganggang-deploy-key\n  IdentitiesOnly yes\n' > ~/.ssh/config
   echo "github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl" >> ~/.ssh/known_hosts
   nix shell nixpkgs#git nixpkgs#openssh nixpkgs#nixos-rebuild \
     -c nixos-rebuild switch --flake github:larsschwegmann/nix-config#kamino-ganggang
   rm ~/ganggang-deploy-key ~/.ssh/config
   ```

   As with kamino-claude, the switch from the old template can hang at "reload dbus-broker" (26.11
   replaces dbus-daemon with dbus-broker). The new system is installed by then: `pct reboot 216`
   on the Proxmox host.

8. **Ingress.** `nixos-rebuild switch --flake github:larsschwegmann/nix-config#kamino-http-ingress`
   on that host (or wait for its 04:00 auto-upgrade). The ACME wildcard `*.0x4c53.net` covers the name.

9. **Telegram.** Only one process may poll a bot token: stop any local `make api-tg` first. In
   @BotFather → the bot → Bot Settings → Configure Mini App, set the URL to
   `https://ganggang.0x4c53.net`.

10. **Check.** `https://ganggang.0x4c53.net` from outside shows "Bitte in Telegram öffnen". Write
    to the bot: it answers. Add it to a test group (only the owners in `ownerTelegramIds` can).

## Operations

- Logs: `journalctl -u ganggang-api -u ganggang-web`. Migrations run before every API start.
- CLI: `sudo -u ganggang ganggang groups`, `sudo -u ganggang ganggang feedback` (what members wrote
  to the bot; `--done <id>` marks it handled).
- Backups: `ls /var/backup/ganggang`; restore with `runuser -u ganggang -- pg_restore --clean -d ganggang <file>`.
- Event detection (v1.1+): needs `secrets/ganggang-openrouter-key.age`
  (`printf %s "$KEY" | scripts/encrypt-secret.sh ganggang-openrouter-key`) and 8 GB RAM for the
  classifier (`pct set 216 --memory 8192` on kamino). Each group switches it on in the app.
- Birthdays for everyone at once: `sudo -u ganggang ganggang birthday --file <file>` with lines like
  `@kevin 24.12.1996`, then delete the file; `ganggang birthdays` lists them.
- Updating: push to ganggang-events' `main`; the nightly lock update and auto-upgrade deploy it. Right
  away: `nix flake update ganggang`, push, then on the host
  `nixos-rebuild switch --refresh --flake github:larsschwegmann/nix-config#kamino-ganggang`.
