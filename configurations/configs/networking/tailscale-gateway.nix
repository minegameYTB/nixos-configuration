{ pkgs, ... }:

{
  ### No `--operator` here: headless VM, no graphical user drives the CLI.
  ### motdNotice: no graphical session to notify either, so a pending
  ### login URL is shown as MOTD at console/SSH session start instead.
  imports = [ (import ./tailscale-login.nix { motdNotice = true; }) ];

  ### Tailscale gateway role: exit node + subnet router enabled by default.
  ###
  ### useRoutingFeatures = "both":
  ###   - "server" half enables IP forwarding (this node forwards packets)
  ###   - "client" half keeps the loose reverse-path filtering required for
  ###     routed tailnet traffic
  ###
  ### extraSetFlags (re-applied by tailscaled-set and again by
  ### tailscale-login-notify once the node is authenticated):
  ###   - --advertise-exit-node: route clients' Internet traffic through this
  ###     always-on VM (home uplink, home public IP)
  ###   - --advertise-routes=192.168.1.0/24: expose the LAN where Proxmox
  ###     lives to the tailnet — adjust the subnet if your LAN differs
  ###
  ### Both need approval: admin console (Machines → this node → Edit route
  ### settings) or autoApprovers.exitNode / autoApprovers.routes in the tailnet
  ### policy file. Approvals are not retroactive: re-advertise after changing
  ### the policy. Remote clients must also accept subnet routes
  ### ("Use subnet routes" in mobile apps, --accept-routes on Linux).
  services.tailscale = {
    enable = true;
    ### Tailscale from nixpkgs-unstable (pkgsUnstable, see overlay.nix)
    package = pkgs.pkgsUnstable.tailscale;
    openFirewall = true;
    useRoutingFeatures = "both";
    extraSetFlags = [
      "--advertise-exit-node"
      "--advertise-routes=192.168.1.0/24"
    ];
  };
}
