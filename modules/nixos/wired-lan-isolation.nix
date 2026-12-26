{ config, lib, pkgs, ... }:
let
  iface = "enp12s0";

  # The gateway and the on-link prefixes are only known while the cable is
  # connected, so the chains are rebuilt on every firewall reload. The
  # home-network dispatcher reloads the firewall on up/down; the dispatcher
  # below adds the DHCP and connectivity events that can change the
  # addresses later.
  isolation = pkgs.writeShellScript "nexos-wired-lan-isolation" ''
    export PATH=${lib.makeBinPath [ pkgs.iproute2 pkgs.iptables pkgs.coreutils pkgs.gnused ]}:$PATH
    set -eu
    iface=${iface}
    mode="''${1:-apply}"

    if [ "$mode" = stop ]; then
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

    gw4=$(${pkgs.iproute2}/bin/ip -4 route show default dev "$iface" \
      | sed -n 's/.* via \([^ ]*\).*/\1/p' | head -n 1)
    gw6=$(${pkgs.iproute2}/bin/ip -6 route show default dev "$iface" \
      | sed -n 's/.* via \([^ ]*\).*/\1/p' | sed 's/%.*//' | head -n 1)

    # Inbound: only the gateway may initiate L3 traffic. DHCP and IPv6
    # neighbour discovery have to work before the gateway is known, so they
    # stay accepted; everything else new from the link is dropped.
    iptables -w -A nexos-wired-in -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
    ip6tables -w -A nexos-wired-in -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
    iptables -w -A nexos-wired-in ! -i "$iface" -j RETURN
    ip6tables -w -A nexos-wired-in ! -i "$iface" -j RETURN
    iptables -w -A nexos-wired-in -p udp --sport 67 --dport 68 -j RETURN
    ip6tables -w -A nexos-wired-in -p udp --sport 547 --dport 546 -j RETURN
    ip6tables -w -A nexos-wired-in -p icmpv6 --icmpv6-type 133:136 -j RETURN
    if [ -n "$gw4" ]; then
      iptables -w -A nexos-wired-in -s "$gw4" -j RETURN
    fi
    if [ -n "$gw6" ]; then
      ip6tables -w -A nexos-wired-in -s "$gw6" -j RETURN
    fi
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
    ip6tables -w -A nexos-wired-out -d fe80::/10 -j DROP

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
}
