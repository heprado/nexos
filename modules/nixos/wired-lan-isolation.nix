{ config, lib, pkgs, ... }:
let
  iface = "enp12s0";
  cfg = config.nexos.wiredLanIsolation;
  exceptions = cfg.exceptions;

  isV6 = e: lib.hasInfix ":" e.ip;
  extraMacs = lib.concatStringsSep " " (map (e: e.mac) exceptions);

  inRules = lib.concatMapStrings (e:
    let
      sport = lib.optionalString (e.sourcePort != null) " --sport ${toString e.sourcePort}";
      cmd = if isV6 e then "ip6tables" else "iptables";
    in ''
      ${cmd} -w -A nexos-wired-in -s ${lib.escapeShellArg e.ip} -p ${e.protocol}${sport} --dport ${toString e.destinationPort} -m conntrack --ctstate NEW -j RETURN
    '') exceptions;

  outRules = lib.concatMapStrings (e:
    let cmd = if isV6 e then "ip6tables" else "iptables";
    in ''
      ${cmd} -w -A nexos-wired-out -d ${lib.escapeShellArg e.ip} -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
    '') exceptions;

  ndOutRules = lib.concatMapStrings (e:
    lib.optionalString (isV6 e) (lib.concatMapStrings (t: ''
      ip6tables -w -A nexos-wired-out -d ${lib.escapeShellArg e.ip} -p icmpv6 --icmpv6-type ${toString t} -j RETURN
    '') [ 133 134 135 136 ])) exceptions;

  arpAllow = lib.concatMapStrings (e:
    lib.optionalString (!(isV6 e)) ''
      ether type arp arp operation reply arp daddr ip == ${e.ip} accept
    '') exceptions;

  # The gateway and the on-link prefixes are only known while the cable is
  # connected, so the chains are rebuilt on every firewall reload. The
  # home-network dispatcher reloads the firewall on up/down; the dispatcher
  # below adds the DHCP and connectivity events that can change the
  # addresses later.
  isolation = pkgs.writeShellScript "nexos-wired-lan-isolation" ''
    export PATH=${lib.makeBinPath [ pkgs.iproute2 pkgs.iptables pkgs.nftables pkgs.iputils pkgs.coreutils pkgs.gnused ]}:$PATH
    set -eu
    iface=${iface}
    mode="''${1:-apply}"

    if [ "$mode" = stop ]; then
      ${pkgs.nftables}/bin/nft delete table netdev nexos_wired_l2 2>/dev/null || true
      for cmd in iptables ip6tables; do
        $cmd -w -D nixos-fw -j nexos-wired-in 2>/dev/null || true
        $cmd -w -D OUTPUT -j nexos-wired-out 2>/dev/null || true
        $cmd -w -F nexos-wired-in 2>/dev/null || true
        $cmd -w -X nexos-wired-in 2>/dev/null || true
        $cmd -w -F nexos-wired-out 2>/dev/null || true
        $cmd -w -X nexos-wired-out 2>/dev/null || true
      done
      exit 0
    fi

    for cmd in iptables ip6tables; do
      $cmd -w -N nexos-wired-in 2>/dev/null || true
      $cmd -w -F nexos-wired-in
      $cmd -w -N nexos-wired-out 2>/dev/null || true
      $cmd -w -F nexos-wired-out
    done

    # Rebuild the L2 table below; the gateway MACs are resolved after this.
    ${pkgs.nftables}/bin/nft delete table netdev nexos_wired_l2 2>/dev/null || true

    gw4=$(${pkgs.iproute2}/bin/ip -4 route show default dev "$iface" \
      | sed -n 's/.* via \([^ ]*\).*/\1/p' | head -n 1)
    gw6=$(${pkgs.iproute2}/bin/ip -6 route show default dev "$iface" \
      | sed -n 's/.* via \([^ ]*\).*/\1/p' | sed 's/%.*//' | head -n 1)

    # Resolve the gateway MACs. A ping is only used to provoke ARP/ND; the
    # MAC is read back from the neighbour table.
    mac4=""
    mac6=""
    if [ -n "$gw4" ]; then
      mac4=$(${pkgs.iproute2}/bin/ip -4 neigh show dev "$iface" \
        | sed -n "s/^$gw4 .*lladdr \([0-9a-fA-F:]*\).*/\1/p" | head -n 1)
      if [ -z "$mac4" ]; then
        ping -c 1 -W 1 -I "$iface" "$gw4" >/dev/null 2>&1 || true
        mac4=$(${pkgs.iproute2}/bin/ip -4 neigh show dev "$iface" \
          | sed -n "s/^$gw4 .*lladdr \([0-9a-fA-F:]*\).*/\1/p" | head -n 1)
      fi
    fi
    if [ -n "$gw6" ]; then
      mac6=$(${pkgs.iproute2}/bin/ip -6 neigh show dev "$iface" \
        | sed -n "s/^$gw6 .*lladdr \([0-9a-fA-F:]*\).*/\1/p" | head -n 1)
      if [ -z "$mac6" ]; then
        ping -6 -c 1 -W 1 -I "$iface" "$gw6" >/dev/null 2>&1 || true
        mac6=$(${pkgs.iproute2}/bin/ip -6 neigh show dev "$iface" \
          | sed -n "s/^$gw6 .*lladdr \([0-9a-fA-F:]*\).*/\1/p" | head -n 1)
      fi
    fi

    full_l2=1
    [ -n "$gw4$gw6" ] || full_l2=0
    if [ -n "$gw4" ] && [ -z "$mac4" ]; then full_l2=0; fi
    if [ -n "$gw6" ] && [ -z "$mac6" ]; then full_l2=0; fi
    macs=""
    for mac in "$mac4" "$mac6" ${extraMacs}; do
      [ -n "$mac" ] || continue
      case " $macs " in
        *" $mac "*) ;;
        *)
          if [ -n "$macs" ]; then macs="$macs $mac"; else macs="$mac"; fi
          ;;
      esac
    done

    # Inbound: only the gateway may initiate L3 traffic. DHCP and IPv6
    # neighbour discovery have to work before the gateway is known, so they
    # stay accepted; everything else new from the link is dropped.
    iptables -w -A nexos-wired-in -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
    ip6tables -w -A nexos-wired-in -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
    iptables -w -A nexos-wired-in ! -i "$iface" -j RETURN
    ip6tables -w -A nexos-wired-in ! -i "$iface" -j RETURN
    iptables -w -A nexos-wired-in -p udp --sport 67 --dport 68 -j RETURN
    ip6tables -w -A nexos-wired-in -p udp --sport 547 --dport 546 -j RETURN
    for ndtype in 133 134 135 136; do
      ip6tables -w -A nexos-wired-in -p icmpv6 --icmpv6-type "$ndtype" -j RETURN
    done
    if [ -n "$gw4" ]; then
      iptables -w -A nexos-wired-in -s "$gw4" -j RETURN
    fi
    if [ -n "$gw6" ]; then
      ip6tables -w -A nexos-wired-in -s "$gw6" -j RETURN
    fi
    ${inRules}
    iptables -w -A nexos-wired-in -j DROP
    ip6tables -w -A nexos-wired-in -j DROP

    # Outbound: the gateway and internet routes are allowed; every direct
    # destination in an on-link prefix is dropped. IPv6 link-local peers
    # are blocked too. The multicast groups needed for IPv6 discovery and
    # MLD stay available; other multicast (mDNS, LLMNR, SSDP) is dropped.
    iptables -w -A nexos-wired-out ! -o "$iface" -j RETURN
    ip6tables -w -A nexos-wired-out ! -o "$iface" -j RETURN
    iptables -w -A nexos-wired-out -d 224.0.0.0/4 -j DROP
    ip6tables -w -A nexos-wired-out -d ff02::1/128 -j RETURN
    ip6tables -w -A nexos-wired-out -d ff02::2/128 -j RETURN
    ip6tables -w -A nexos-wired-out -d ff02::16/128 -j RETURN
    ip6tables -w -A nexos-wired-out -d ff02::1:2/128 -j RETURN
    ip6tables -w -A nexos-wired-out -d ff02::1:ff00:0/104 -j RETURN
    ip6tables -w -A nexos-wired-out -d ff00::/8 -j DROP
    if [ -n "$gw4" ]; then
      iptables -w -A nexos-wired-out -d "$gw4" -j RETURN
    fi
    if [ -n "$gw6" ]; then
      ip6tables -w -A nexos-wired-out -d "$gw6" -j RETURN
    fi
    ${outRules}
    ${ndOutRules}
    ip6tables -w -A nexos-wired-out -d fe80::/10 -j DROP

    # L2: only the gateway and the exception MACs may exchange unicast
    # frames with us. Broadcast/multicast still arrives (ARP/ND), but the
    # output rules above make sure the host does not answer a peer's ARP/ND
    # at L3. If a gateway MAC cannot be resolved, fall back to dropping ARP
    # replies whose target protocol address is not allowed.
    if [ "$full_l2" = 1 ]; then
      ${pkgs.nftables}/bin/nft -f - <<EOF
table netdev nexos_wired_l2 {
  chain ingress {
    type filter hook ingress device "$iface" priority filter;
    meta pkttype { broadcast, multicast } accept
    ether saddr != { $macs } drop
  }
  chain egress {
    type filter hook egress device "$iface" priority filter;
    meta pkttype { broadcast, multicast } accept
    ether daddr != { $macs } drop
  }
}
EOF
    elif [ -n "$gw4" ]; then
      ${pkgs.nftables}/bin/nft -f - <<EOF
table netdev nexos_wired_l2 {
  chain egress {
    type filter hook egress device "$iface" priority filter;
    ${arpAllow}
    ether type arp arp operation reply arp daddr ip != $gw4 drop
  }
}
EOF
    fi

    while read -r net rest; do
      [ -n "$net" ] || continue
      iptables -w -A nexos-wired-out -d "$net" -j DROP
    done < <(${pkgs.iproute2}/bin/ip -4 route show dev "$iface" scope link)

    while read -r net rest; do
      [ -n "$net" ] || continue
      case "$net" in
        default|ff00::/8|fe80::*) continue ;;
      esac
      case " $rest " in
        *" via "*) continue ;;
      esac
      ip6tables -w -A nexos-wired-out -d "$net" -j DROP
    done < <(${pkgs.iproute2}/bin/ip -6 route show dev "$iface")

    for cmd in iptables ip6tables; do
      $cmd -w -D nixos-fw -j nexos-wired-in 2>/dev/null || true
      $cmd -w -I nixos-fw 1 -j nexos-wired-in
      $cmd -w -D OUTPUT -j nexos-wired-out 2>/dev/null || true
      $cmd -w -I OUTPUT 1 -j nexos-wired-out
    done
  '';
in
{
  options.nexos.wiredLanIsolation.exceptions = lib.mkOption {
    type = lib.types.listOf (lib.types.submodule {
      options = {
        mac = lib.mkOption {
          type = lib.types.str;
          description = "Source MAC allowed at L2.";
        };
        ip = lib.mkOption {
          type = lib.types.str;
          description = "Source IP/CIDR allowed at L3 for inbound connections.";
        };
        protocol = lib.mkOption {
          type = lib.types.enum [ "tcp" "udp" ];
          default = "tcp";
          description = "Transport protocol of the inbound rule.";
        };
        sourcePort = lib.mkOption {
          type = lib.types.nullOr lib.types.port;
          default = null;
          description = "Source port to match; null means any.";
        };
        destinationPort = lib.mkOption {
          type = lib.types.port;
          description = "Local destination port on this host.";
        };
      };
    });
    default = [ ];
    description = ''
      Inbound exceptions to the wired gateway-only isolation. Each rule
      allows L2 frames from the MAC, and L3 NEW connections from the IP to
      the local destination port (optionally matching the source port).
      Replies are allowed statefully; new outbound connections stay blocked.
    '';
  };

  config = {
    networking.firewall.extraCommands = "${isolation} apply";
    networking.firewall.extraStopCommands = "${isolation} stop";

    # Refresh the chains once the wired connection has its gateway/prefix.
    # (The home-network dispatcher already reloads on up/down; this adds the
    # DHCP and connectivity events that can change the addresses later.)
    networking.networkmanager.dispatcherScripts = [
      {
        type = "basic";
        source = pkgs.writeShellScript "nexos-wired-isolation-refresh" ''
          case "''${2:-}" in
            dhcp4-change | dhcp6-change)
              [ "''${1:-}" = "${iface}" ] || exit 0
              ;;
            connectivity-change)
              ;;
            *)
              exit 0
              ;;
          esac
          ${config.systemd.package}/bin/systemctl --no-block reload firewall.service
        '';
      }
    ];
  };
}
