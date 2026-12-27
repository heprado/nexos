# Per-interface LAN rules for services.lanIsolation.
#
# The mode is selected in configuration.nix: allowlist means rules allow
# traffic; denylist means rules deny it. Every key is a configured interface.
# In allowlist an empty list leaves only the gateway; in denylist an empty
# list leaves the interface open. Each rule matches L2 `mac` and a new L3
# connection from `ip` to the local `destinationPort` for `protocol`,
# optionally matching the remote `sourcePort` (null = any).
{
  "enp12s0" = [
    # {
    #   mac = "aa:bb:cc:dd:ee:ff";
    #   ip = "192.168.15.50";
    #   protocol = "tcp";
    #   sourcePort = 12345;
    #   destinationPort = 22;
    # }
  ];
}
