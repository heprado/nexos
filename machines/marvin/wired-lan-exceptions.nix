# Inbound exceptions to the wired-LAN gateway-only isolation.
#
# Each rule allows L2 frames from `mac`, and new L3 connections from `ip` to
# the local `destinationPort` for `protocol`, optionally matching the remote
# `sourcePort` (null = any). Replies pass automatically; new outbound
# connections to that host stay blocked.
[
  # {
  #   mac = "aa:bb:cc:dd:ee:ff";
  #   ip = "192.168.15.50";
  #   protocol = "tcp";
  #   sourcePort = 12345;
  #   destinationPort = 22;
  # }
]
