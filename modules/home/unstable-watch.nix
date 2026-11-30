{ pkgs, ... }:
let
  # Tells the desktop (notify-send) each time Hydra
  # advances nixos-unstable, i.e. a new channel release whose packages are
  # in the binary cache -- the moment `nfu` is worth running. The channel
  # URL redirects to its release, named like nixos-26.11pre1113206.f4a03c008967;
  # a different name than last time means it moved. The first run only
  # records the current release.
  unstable-watch = pkgs.writeShellApplication {
    name = "unstable-watch";
    runtimeInputs = [ pkgs.coreutils pkgs.curl pkgs.gnugrep pkgs.gnused pkgs.libnotify ];
    text = ''
      state="''${XDG_STATE_HOME:-$HOME/.local/state}/nexos/unstable-release"

      # Offline or channels.nixos.org down: try again on the next tick.
      release=$(curl -fsSI --max-time 30 https://channels.nixos.org/nixos-unstable \
        | grep -i '^location:' | sed -E 's|.*/||; s/\r$//') || exit 0
      [ -n "$release" ] || exit 0

      last=$(cat "$state" 2> /dev/null || true)
      [ "$release" = "$last" ] && exit 0

      mkdir -p "$(dirname "$state")"
      if [ -z "$last" ]; then
        printf '%s\n' "$release" > "$state"
        exit 0
      fi

      version=''${release#nixos-}
      title="nixos-unstable avançou"
      body="''${version%.*} (''${version##*.}). Hora de rodar o nfu."

      notify-send --app-name=nexos "$title" "$body" || true

      printf '%s\n' "$release" > "$state"
    '';
  };
in
{
  home.packages = [ unstable-watch ];

  systemd.user.services.unstable-watch = {
    Unit.Description = "Notify when Hydra advances nixos-unstable";
    Service = {
      Type = "oneshot";
      ExecStart = "${unstable-watch}/bin/unstable-watch";
    };
  };

  # Hourly is plenty: the channel moves every day or few. Persistent runs a
  # missed check right after the laptop wakes or boots.
  systemd.user.timers.unstable-watch = {
    Unit.Description = "Check nixos-unstable hourly";
    Timer = {
      OnCalendar = "hourly";
      Persistent = true;
      RandomizedDelaySec = "5m";
    };
    Install.WantedBy = [ "timers.target" ];
  };
}
