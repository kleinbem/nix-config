# Only Caddy (and this host) may reach `auth = true` containers, which rely
# on Caddy's forward_auth and have no login; every host routes to every
# container subnet. Allowed: core-pi's LAN IP (Caddy's cross-host traffic is
# masqueraded to it), Caddy's container IP, this host's bridge IP (also the
# NetBird masquerade source). nftables hosts get their own table (a drop in any
# base chain beats zero-trust.nix's accepts); iptables hosts (orin-nano) a
# chain in FORWARD.
{
  config,
  lib,
  myInventory,
  ...
}:
let
  inherit (config.my.network) subnet hostAddress;
  inherit (config.networking) hostName;
  # Every fleet container subnet is a /24 (network-routing.nix). A node with
  # `host` belongs to that host only: orin-nano reuses nixos-nvme's subnet.
  prefix = lib.removeSuffix ".0/24" subnet;
  onThisHost = n: if n ? host then n.host == hostName else lib.hasPrefix "${prefix}." n.ip;
  guarded = lib.filterAttrs (
    _: n: (n.auth or false) && n ? port && onThisHost n
  ) myInventory.network.nodes;
  sourceList = [
    myInventory.hosts.core-pi.ip
    myInventory.network.nodes.caddy.ip
    hostAddress
  ];
  sources = lib.concatStringsSep ", " sourceList;
  mkRules = name: n: ''
    ip daddr ${n.ip} tcp dport ${toString n.port} ip saddr { ${sources} } accept comment "forward-auth guard: Caddy -> ${name}"
    ip daddr ${n.ip} tcp dport ${toString n.port} log prefix "FA-GUARD: " drop comment "forward-auth guard: ${name} only via Caddy"'';

  # Each start fills a fresh fa-guard-* chain and jumps to it before removing
  # the others, so the guard never lapses and no live chain is flushed, even
  # after an interrupted start.
  chain = "fa-guard";
  next = "$fa_guard";
  reloadMarker = "/run/fa-guard.reloading";
  dropOthers = keep: ''
    for c in $(iptables -w -S | sed -n 's/^-N \(${chain}-[^ ]*\)$/\1/p'); do
      [ "$c" = "${keep}" ] && continue
      while iptables -w -D FORWARD -j "$c" 2>/dev/null; do :; done
      iptables -w -F "$c"
      iptables -w -X "$c"
    done
  '';
  dropUnattached = ''
    for c in $(iptables -w -S | sed -n 's/^-N \(${chain}-[^ ]*\)$/\1/p'); do
      if ! iptables -w -C FORWARD -j "$c" 2>/dev/null; then
        iptables -w -F "$c"
        iptables -w -X "$c"
      fi
    done
  '';
  mkIptablesRules =
    _: n:
    let
      match = "-d ${n.ip} -p tcp --dport ${toString n.port}";
    in
    lib.concatMapStrings (s: "iptables -w -A ${next} ${match} -s ${s} -j RETURN\n") sourceList
    + ''
      iptables -w -A ${next} ${match} -j LOG --log-prefix "FA-GUARD: "
      iptables -w -A ${next} ${match} -j DROP
    '';
in
{
  config = lib.mkMerge [
    (lib.mkIf (config.networking.nftables.enable && guarded != { }) {
      # `ct state` in the bridge family requires nf_conntrack_bridge.
      boot.kernelModules = [ "nf_conntrack_bridge" ];
      networking.nftables.tables = {
        forward-auth-guard = {
          family = "inet";
          content = ''
            chain forward {
              type filter hook forward priority filter - 1; policy accept;
              ct state established,related accept
            ${lib.concatStringsSep "\n" (lib.mapAttrsToList mkRules guarded)}
            }
          '';
        };
        # Same-bridge L2 container-to-container traffic does not traverse the
        # inet forward hook (br_netfilter is intentionally unloaded). Enforce
        # the guard at the bridge hook regardless of my.zeroTrust.bridge mode.
        forward-auth-guard-bridge = {
          family = "bridge";
          content = ''
            chain forward {
              type filter hook forward priority filter - 1; policy accept;
              meta ibrname != "${config.my.network.bridge}" accept
              ether type != ip accept
              ct state established,related accept
            ${lib.concatStringsSep "\n" (lib.mapAttrsToList mkRules guarded)}
            }
          '';
        };
      };
    })
    (lib.mkIf
      (!config.networking.nftables.enable && config.networking.firewall.enable && guarded != { })
      {
        networking.firewall.extraCommands = lib.mkMerge [
          ''
            fa_guard="${chain}-$(date +%s)-$$"
            iptables -w -N ${next}
            iptables -w -A ${next} -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
            ${lib.concatStrings (lib.mapAttrsToList mkIptablesRules guarded)}
            iptables -w -I FORWARD 1 -j ${next}
            ${dropOthers next}
          ''
          (lib.mkAfter ''
            rm -f ${reloadMarker}
          '')
        ];
        # firewall-reload runs extraStopCommands while INPUT -> nixos-drop is
        # present, then runs firewall-start; if firewall-start fails, NixOS
        # deletes INPUT -> nixos-drop and calls firewall-stop. Track reloads
        # with reloadMarker so a failed reload preserves the active guard in
        # FORWARD (dropping only unattached partial chains), while a deliberate
        # `systemctl stop firewall` removes all guard chains.
        networking.firewall.extraStopCommands = ''
          if iptables -w -C INPUT -j nixos-drop 2>/dev/null; then
            : > ${reloadMarker}
          elif [ -f ${reloadMarker} ]; then
            rm -f ${reloadMarker}
            ${dropUnattached}
          else
            ${dropOthers ""}
          fi
        '';
      }
    )
  ];
}
