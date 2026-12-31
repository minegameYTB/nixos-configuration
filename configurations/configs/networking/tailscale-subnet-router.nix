{ lib, ... }:

{
  ### Subnet router: advertise the house LAN so tailnet nodes elsewhere
  ### (phone on mobile data, laptop away from home) can reach 192.168.1.0/24
  ### through this machine (always-on physical box on that LAN).
  ###
  ### useRoutingFeatures = "both":
  ###   - "server" half turns IP forwarding on (this node now forwards
  ###     packets, unlike the client-only preset in tailscale.nix)
  ###   - "client" half keeps the loose reverse-path filtering and the
  ###     exit-node / subnet-router client behaviour
  ###
  ### The route still needs approval: admin console (Machines → this node →
  ### Edit route settings) or autoApprovers.routes in the tailnet policy file.
  ### Approvals are not retroactive: (re)advertise after the policy change
  ### (next boot's tailscaled-set, or `tailscale set --advertise-routes=…`).
  ### Clients outside must also accept subnet routes ("Use subnet routes"
  ### in the Android/iOS app, `--accept-routes` on Linux).
  services.tailscale = {
    useRoutingFeatures = lib.mkForce "both";
    extraSetFlags = [ "--advertise-routes=192.168.1.0/24" ];
  };
}
