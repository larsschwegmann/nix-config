# Edit this configuration file to define what should be installed on
# your system. Help is available in the configuration.nix(5) man page, on
# https://search.nixos.org/options and in the NixOS manual (`nixos-help`).

{
  config,
  lib,
  pkgs,
  inputs,
  modulesPath,
  ...
}:

let
  # kamino-hoard-sync's static IP (Proxmox), where Traefik forwards sync.hoardapp.dev to.
  hoardSyncAddress = "192.168.36.210";
  # kamino-revo's static IP (Proxmox), where Traefik forwards time.0x4c53.net to.
  revoAddress = "192.168.36.211";
  # kamino-ganggang's static IP (Proxmox), where Traefik forwards ganggang.0x4c53.net to.
  ganggangAddress = "192.168.36.212";
  # Fixed IPv6 (ULA of the home network) for unbound, so the Fritzbox can hand it out as the local
  # DNSv6 server. Otherwise clients also get the Fritzbox's own IPv6 DNS, which answers *.0x4c53.net with
  # the public address; after a hiccup some (Chrome, the desk display) stay there and hit lan-only's 403.
  dnsAddress6 = "fd2a:d7c6:f726::53";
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

  networking.hostName = "kamino-http-ingress";
  networking.interfaces.eth0.ipv6.addresses = [
    {
      address = dnsAddress6;
      prefixLength = 64;
    }
  ];
  # With manageNetwork = false, Proxmox writes /etc/systemd/network/eth0.network (DHCP = ipv4,
  # IPv6AcceptRA = false). The interface above makes NixOS generate 40-eth0.network, which networkd picks
  # first and which says DHCP=no: the host lost its IPv4 address. So 40-eth0 has to do what PVE's did.
  systemd.network.networks."40-eth0".networkConfig = {
    DHCP = lib.mkForce "ipv4";
    IPv6AcceptRA = false;
  };
  networking.hostId = "3a11c6dc";

  # security.pam.services.sshd.allowNullPassword = true;

  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

  ###############################

  # ACME config
  security.acme = {
    acceptTerms = true;
    defaults.email = "info@0x4c53.net";

    certs."0x4c53.net" = {
      domain = "0x4c53.net";
      extraDomainNames = [ "*.0x4c53.net" ];
      dnsProvider = "cloudflare";
      # Bypass local unbound: it caches the challenge NXDOMAIN for 30min, outlasting lego's propagation timeout
      dnsResolver = "1.1.1.1:53";
      environmentFile = "/etc/secrets/acme/cloudflare.ini";
      # Traefik doesn't watch cert files, so restart it to pick up renewed certs
      reloadServices = [ "traefik" ];
    };

    certs."hoardapp.dev" = {
      domain = "hoardapp.dev";
      extraDomainNames = [ "*.hoardapp.dev" ];
      dnsProvider = "cloudflare";
      dnsResolver = "1.1.1.1:53";
      # CLOUDFLARE_DNS_API_TOKEN, scoped to DNS edit on the hoardapp.dev zone (ops/hoard-sync-setup.md in the private hoardapp repo)
      environmentFile = config.age.secrets.hoardapp-cloudflare-env.path;
      reloadServices = [ "traefik" ];
    };
  };

  age.secrets.hoardapp-cloudflare-env.file = ../../secrets/kamino-http-ingress-hoardapp-cloudflare-env.age;

  # Traefik
  users.users.traefik.extraGroups = [ "acme" ];
  services.traefik = {
    enable = true;
    staticConfigOptions = {
      global = {
        checkNewVersion = false;
        sendAnonymousUsage = false;
      };

      entryPoints = {
        web = {
          address = ":80";
          http.redirections.entrypoint = {
            to = "websecure";
            scheme = "https";
          };
        };
        websecure = {
          address = ":443";
        };

      };
      # providers.docker.exposedByDefault = false;
    };
    dynamicConfigOptions = {
      tls = {
        stores.default = {
          defaultCertificate = {
            certFile = "/var/lib/acme/0x4c53.net/cert.pem";
            keyFile = "/var/lib/acme/0x4c53.net/key.pem";
          };
        };

        certificates = [
          {
            certFile = "/var/lib/acme/0x4c53.net/cert.pem";
            keyFile = "/var/lib/acme/0x4c53.net/key.pem";
            stores = "default";
          }
          {
            certFile = "/var/lib/acme/hoardapp.dev/cert.pem";
            keyFile = "/var/lib/acme/hoardapp.dev/key.pem";
            stores = "default";
          }
        ];
      };

      http.routers = {
        jellyfin = {
          rule = "Host(`jellyfin.0x4c53.net`)";
          entryPoints = [ "websecure" ];
          service = "jellyfin";
          tls = {
            domains = {
              main = [ "0x4c53.net" ];
              sans = [ "*.0x4c53.net" ];
            };
          };
        };
        plex = {
          rule = "Host(`plex.0x4c53.net`)";
          entryPoints = [ "websecure" ];
          service = "plex";
          tls = {
            domains = {
              main = [ "0x4c53.net" ];
              sans = [ "*.0x4c53.net" ];
            };
          };
        };
        # Revo time tracking on kamino-revo: home network (and the Fritzbox VPN) only, see lan-only
        time = {
          rule = "Host(`time.0x4c53.net`)";
          entryPoints = [ "websecure" ];
          service = "revo";
          middlewares = [ "lan-only" ];
          tls = {
            domains = {
              main = [ "0x4c53.net" ];
              sans = [ "*.0x4c53.net" ];
            };
          };
        };
        # GangGang Events on kamino-ganggang: public on purpose (no lan-only), because the friends'
        # Telegram apps load the Mini App and Google Calendar fetches the feed from the internet.
        # Everything there needs Telegram-signed initData or a secret calendar token.
        ganggang = {
          rule = "Host(`ganggang.0x4c53.net`)";
          entryPoints = [ "websecure" ];
          service = "ganggang";
          tls = {
            domains = {
              main = [ "0x4c53.net" ];
              sans = [ "*.0x4c53.net" ];
            };
          };
        };
        # GangGang's admin page (audit log, feedback) only from the home network. Its rule is longer than
        # the one above, so Traefik tries it first. The app checks the client address too.
        ganggang-admin = {
          rule = "Host(`ganggang.0x4c53.net`) && (PathPrefix(`/admin`) || PathPrefix(`/api/admin`))";
          entryPoints = [ "websecure" ];
          service = "ganggang";
          middlewares = [ "lan-only" ];
          tls = {
            domains = {
              main = [ "0x4c53.net" ];
              sans = [ "*.0x4c53.net" ];
            };
          };
        };
        # Hoard Sync on kamino-hoard-sync (modules/hoard-sync)
        sync = {
          rule = "Host(`sync.hoardapp.dev`)";
          entryPoints = [ "websecure" ];
          service = "hoard-sync";
          tls = {
            domains = {
              main = [ "hoardapp.dev" ];
              sans = [ "*.hoardapp.dev" ];
            };
          };
        };
        sync-staging = {
          rule = "Host(`sync-staging.hoardapp.dev`)";
          entryPoints = [ "websecure" ];
          service = "hoard-sync-staging";
          tls = {
            domains = {
              main = [ "hoardapp.dev" ];
              sans = [ "*.hoardapp.dev" ];
            };
          };
        };
      };

      # cloudgw forwards the internet without masquerading, so outside requests arrive over wg0
      # with their public source address and get a 403. LAN clients resolve the name to this host
      # (unbound below) and come from the home subnet; Fritzbox VPN clients get addresses in it too.
      http.middlewares.lan-only.ipAllowList.sourceRange = [
        "192.168.36.0/24"
        "127.0.0.1/32"
      ];

      http.services = {
        jellyfin = {
          loadBalancer.servers = [
            {
              url = "http://192.168.36.69:8096";
            }
          ];
        };
        plex = {
          loadBalancer.servers = [
            {
              url = "http://192.168.36.69:32400";
            }
          ];
        };
        revo = {
          loadBalancer.servers = [
            {
              url = "http://${revoAddress}:3000";
            }
          ];
        };
        ganggang = {
          loadBalancer.servers = [
            {
              url = "http://${ganggangAddress}:3000";
            }
          ];
        };
        hoard-sync = {
          loadBalancer.servers = [
            {
              url = "http://${hoardSyncAddress}:8080";
            }
          ];
        };
        hoard-sync-staging = {
          loadBalancer.servers = [
            {
              url = "http://${hoardSyncAddress}:8081";
            }
          ];
        };
      };
    };
  };

  # Disable systemd-resolved stub listener so unbound can bind port 53
  services.resolved.enable = false;

  # Unbound DNS resolver with local overrides for 0x4c53.net
  services.unbound = {
    enable = true;
    settings = {
      server = {
        # ::1 is listed in resolv.conf, so listen there too
        interface = [
          "0.0.0.0"
          "::1"
          dnsAddress6
        ];
        ip-freebind = true; # bind dnsAddress6 even if unbound starts before eth0 has it
        # This host has no IPv6 route to the internet. Since 1.26, unbound counts the failed IPv6
        # attempts towards its limit per lookup and answers SERVFAIL, so only ask servers over IPv4.
        # Not do-ip6 = false: that would also stop answering LAN clients over IPv6
        do-not-query-address = "::/0";
        access-control = [
          "192.168.0.0/16 allow"
          "127.0.0.0/8 allow"
          "::1 allow"
          "fd2a:d7c6:f726::/48 allow" # the home network's ULA prefix
        ];

        # Override 0x4c53.net to resolve to the local LAN IP
        # Same for hoardapp.dev: LAN clients reach the sync servers through this Traefik directly
        local-zone = [
          "\"0x4c53.net.\" transparent"
          "\"hoardapp.dev.\" transparent"
        ];
        local-data = [
          "\"jellyfin.0x4c53.net. A 192.168.36.123\""
          "\"plex.0x4c53.net. A 192.168.36.123\""
          "\"time.0x4c53.net. A 192.168.36.123\""
          "\"ganggang.0x4c53.net. A 192.168.36.123\""
          "\"sync.hoardapp.dev. A 192.168.36.123\""
          "\"sync-staging.hoardapp.dev. A 192.168.36.123\""
        ];
      };
    };
  };

  networking.firewall.allowedUDPPorts = [ 53 ];
  networking.firewall.allowedTCPPorts = [
    80
    443
    53
  ];

  # Agenix secret for WireGuard
  age.secrets.wg-private.file = ../../secrets/kamino-http-ingress-wg-private.age;

  # WireGuard tunnel to cloudgw
  networking.wireguard.interfaces.wg0 = {
    ips = [ "192.168.91.2/30" ];
    mtu = 1380;
    privateKeyFile = "/run/agenix/wg-private";
    table = "51820";

    peers = [{
      publicKey = "N/1SnenUOcifsl2izjZfsU5h/lYAa0/qPddq2VFmWiY=";
      allowedIPs = [ "0.0.0.0/0" ];
      endpoint = "91.107.225.201:51820";
      persistentKeepalive = 25;
    }];
  };

  # Policy routing: responses from 192.168.91.2 route back through the tunnel. Owned by networkd itself:
  # it drops rules it didn't make whenever it reloads (every switch that touches the network), which left
  # the old oneshot `ip rule add` service "active" without its rule and the public path dead.
  systemd.network.networks."40-wg0".routingPolicyRules = [
    {
      From = "192.168.91.2";
      Table = 51820;
      Priority = 100;
    }
  ];

  # Trust all traffic on the tunnel interface
  networking.firewall.trustedInterfaces = [ "wg0" ];

  #####################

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
    vim # Do not forget to add an editor to edit configuration.nix! The Nano editor is also installed by default.
    nano
    wget
    git
    htop
    iperf3
    tmux
    tcpdump
  ];

  system.stateVersion = "25.05";
}
