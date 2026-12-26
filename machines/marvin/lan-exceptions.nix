# Per-interface inbound exceptions to LAN isolation.
#
# Every key is an isolated interface; an empty list means only the gateway
# is allowed. Each rule allows L2 frames from `mac`, and new L3 connections
# from `ip` to the local `destinationPort` for `protocol`, optionally matching
# the remote `sourcePort` (null = any). Replies pass automatically; new
# outbound connections to that host stay blocked.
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
