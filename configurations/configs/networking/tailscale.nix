{ pkgs, ... }:

{
  ### withOperator: the GNOME extension drives the local CLI as the
  ### graphical user, so this client grants it `--operator` (the headless
  ### gateway import leaves it off).
  imports = [ (import ./tailscale-login.nix { withOperator = true; }) ];

  ### Tailscale client (host-level: the GNOME extension drives the local
  ### `tailscale` CLI / tailscaled socket, so the daemon must run on the host).
  ###
  ### useRoutingFeatures = "client":
  ###   - sets reverse-path filtering to loose, required to route through
  ###     exit nodes / subnet routers
  ###   - does NOT enable IP forwarding (this node is not a router)
  ###
  ### extraSetFlags (re-applied by tailscaled-set, and again by
  ### tailscale-login-notify once the node is authenticated):
  ###   - --exit-node=auto:any: track the suggested exit node and switch
  ###     automatically when availability/latency change — no node name
  ###     hardcoded here. FAIL-CLOSED: while no exit node is approved and
  ###     online, internet traffic is blackholed on purpose (the exit node
  ###     itself must be auto-approved in the tailnet policy file, see
  ###     autoApprovers.exitNode, otherwise this kills connectivity).
  ###   - --exit-node-allow-lan-access=true: keep the local subnet (LAN)
  ###     reachable while the exit node is active — by default Tailscale
  ###     tunnels everything, LAN included, and 192.168.x.x becomes
  ###     unreachable from this node.
  ###   - --accept-routes=true: actually install the subnet routes other
  ###     nodes advertise (the gateway's 192.168.1.0/24). Linux clients
  ###     ignore subnet routes by default; without this the LAN is only
  ###     reachable through the exit node's default route, and becomes
  ###     unreachable if the exit node is down or deselected even though
  ###     the gateway still answers as subnet router.
  services.tailscale = {
    enable = true;
    ### Tailscale from nixpkgs-unstable (pkgsUnstable, see overlay.nix)
    package = pkgs.pkgsUnstable.tailscale;
    openFirewall = true;
    useRoutingFeatures = "client";
    extraSetFlags = [
      "--exit-node=auto:any"
      "--exit-node-allow-lan-access=true"
      "--accept-routes=true"
    ];
  };
}
