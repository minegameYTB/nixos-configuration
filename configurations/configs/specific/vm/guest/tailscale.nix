{ ... }:

{
  imports = [ ../../../networking/tailscale-login.nix ];

  ### Tailscale (server side): advertises this node as an "exit node"
  ### The clients (hp-probook, vm-desktop) route their traffic through it.
  services.tailscale = {
    enable = true;
    useRoutingFeatures = "server"; # IP forwarding
    openFirewall = true;

    ### Add this node as an "exit node"
    ### (persistent flag re-applied by tailscaled-set; requires the node to be
    ### logged in first — see `sudo tailscale up` / admin console approval)
    extraSetFlags = [
      "--advertise-exit-node"
    ];
  };
}
