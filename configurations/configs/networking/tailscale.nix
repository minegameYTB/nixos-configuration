{ ... }:

{
  imports = [ ./tailscale-login.nix ];

  ### Tailscale client (host-level: the GNOME extension drives the local
  ### `tailscale` CLI / tailscaled socket, so the daemon must run on the host).
  ###
  ### useRoutingFeatures = "client":
  ###   - sets reverse-path filtering to loose, required to route through
  ###     exit nodes / subnet routers
  ###   - does NOT enable IP forwarding (this node is not a router)
  services.tailscale = {
    enable = true;
    openFirewall = true;
    useRoutingFeatures = "client";
  };
}
