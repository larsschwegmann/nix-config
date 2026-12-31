# Nix Config

Flake-based NixOS configuration managing multiple hosts. All hosts are x86_64-linux. Uses nixpkgs 26.11 (stable) with an unstable channel available; `mustafar`, `inference-minion` and `kamino-prusalink` are off and still on 25.11.

## Repository Structure

```
flake.nix              # Entry point — defines all hosts and flake inputs
hosts/<hostname>/      # Per-host config (configuration.nix, hardware-configuration.nix)
modules/               # Reusable NixOS modules with custom.* option namespace
```

## Hosts

| Host | Role | Platform |
|------|------|----------|
| **cloudgw** | Gateway/network server | Bare metal or VM |
| **mustafar** | Desktop workstation (GNOME, home-manager, 1Password, disko) | Bare metal |
| **kamino-immich** | Immich photo service | Proxmox LXC container |
| **kamino-prusalink** | PrusaLink 3D printer integration | Proxmox LXC container |
| **kamino-http-ingress** | HTTP reverse proxy/ingress (Traefik, ACME for 0x4c53.net and hoardapp.dev, Unbound split DNS; routes jellyfin, plex, time, sync) | Proxmox LXC container |
| **kamino-revo** | Revo time tracking: `time.0x4c53.net` (private `revo` input, Postgres, nightly pg_dump). Setup: `docs/kamino-revo.md` | Proxmox LXC container |
| **kamino-ganggang** | GangGang Events: `ganggang.0x4c53.net` (public; private `ganggang` input, Telegram bot + Mini App + iCal feed, Postgres, nightly pg_dump). Setup: `docs/kamino-ganggang.md` | Proxmox LXC container |
| **kamino-hoard-sync** | Hoard Sync: `sync.hoardapp.dev` + `sync-staging.hoardapp.dev`, Garage, Postgres, Litestream | Proxmox LXC container |
| **kamino-claude** | Always-on Claude Code: Remote Control server (tmux, user `lars`, no sudo), rootless podman, nix-ld, direnv, Xvfb `:99` + Chromium for screenshots. Setup: `docs/kamino-claude.md` | Proxmox LXC container |

The `kamino-*` hosts are Proxmox LXC containers (privileged, `sandbox = false`). `mustafar` is the only desktop host and uses home-manager for user-level config.

## Custom Modules

Modules live in `modules/` and follow the `custom.*` option pattern with `enable` toggles:

- **`custom.autoUpgrade`** — Auto-rebuild from `github:larsschwegmann/nix-config` on a schedule. `remoteTrigger.enable` (all kamino-* hosts) lets kamino-claude's key run only `deploy` (that upgrade, now), `status` and `logs <unit> [lines]` as root: from kamino-claude, `ssh kamino-revo deploy`, `ssh self deploy`
- **`custom.nixCleanup`** — Periodic nix store garbage collection and optimisation
- **`custom.hoardSync`** — The whole Hoard Sync service (instances from the private `hoard` flake input, Garage, Postgres, backups, firewall, secrets); hosts only set `tls` and `trustedProxy`. Setup and moving hosts: `ops/` in the private hoardapp repo
- **`modules/1password/`** — 1Password GUI + browser integration (imported directly, no enable toggle)

All server hosts enable `autoUpgrade` and `nixCleanup`.

## Key Commands

```bash
# Build and switch locally (run on the target host)
sudo nixos-rebuild switch --flake .#<hostname>

# Build without switching (dry run)
nixos-rebuild build --flake .#<hostname>

# Update flake inputs
nix flake update
```

## Automation

- **GitHub Actions** (`.github/workflows/update-flake-lock.yml`): Automatically updates `flake.lock` and creates a PR
- **Auto-upgrade**: Hosts with `custom.autoUpgrade.enable = true` pull from the GitHub flake and rebuild on a timer (default 04:00, with 30min random delay)
- **Nix cleanup**: Hosts with `custom.nixCleanup.enable = true` run weekly GC (delete generations >30d) and store optimisation

## Flake Inputs

- `nixpkgs` (nixos-26.11) / `nixpkgs-unstable` / `nixpkgs-2511` (nixos-25.11, end of life: only mustafar, inference-minion and kamino-prusalink, which are off). New releases (May, November) are a manual bump here; the nightly lock update only follows the branch
- `home-manager` (release-25.11, follows `nixpkgs-2511`: only mustafar uses it) / `home-manager-unstable`
- `disko` — declarative disk partitioning (used by mustafar)
- `agenix` — secrets as `secrets/*.age`, recipients in `secrets/secrets.nix`; encrypt with `scripts/encrypt-secret.sh` (brew `age`). This repo is public: never commit plaintext secrets
- `hoard` — the private `larsschwegmann/hoardapp` repo (git+ssh). Only kamino-hoard-sync uses it; it fetches with the agenix deploy key, CI with the `HOARDAPP_DEPLOY_KEY` Actions secret
- `revo` — the private `larsschwegmann/revo-timetracking` repo (git+ssh). Only kamino-revo uses it (`services.revo-timetracking`); the host fetches it with `secrets/revo-deploy-key.age`, CI with the `REVO_DEPLOY_KEY` Actions secret
- `ganggang` — the private `larsschwegmann/ganggang-events` repo (git+ssh). Only kamino-ganggang uses it (`services.ganggang-events`); the host fetches it with `secrets/ganggang-deploy-key.age`, CI with the `GANGGANG_DEPLOY_KEY` Actions secret
- Binary caches: cachix, nixpkgs, nix-community
