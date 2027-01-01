{ pkgs, ... }:

{
  ### No `--operator` here: headless VM, no graphical user drives the CLI.
  ### issueNotice: no graphical session to notify either, so a pending
  ### login URL is shown above the console login prompt instead.
  imports = [ (import ./tailscale-login.nix { issueNotice = true; }) ];

  ### Tailscale gateway role: exit node + subnet router enabled by default.
  ###
  ### useRoutingFeatures = "both":
  ###   - "server" half enables IP forwarding (this node forwards packets)
  ###   - "client" half keeps the loose reverse-path filtering required for
  ###     routed tailnet traffic
  ###
  ### extraUpFlags:
  ###   - --advertise-tags=tag:gateway: authenticate as a role identity
  ###     instead of a user. Tagged devices get node key expiry disabled
  ###     by default, which is what an unattended appliance needs — no
  ###     180-day re-authentication nobody is there to click. The tag must
  ###     exist in the tailnet policy file (tagOwners) before the first
  ###     tagged login, and ACLs must name tag:gateway where they used to
  ###     name the user. Trade-offs of a tagged identity: no Taildrop, no
  ###     SSH initiated toward user-owned devices — neither is needed here.
  ###
  ### extraSetFlags (re-applied by tailscaled-set and again by
  ### tailscale-login-notify once the node is authenticated):
  ###   - --advertise-exit-node: route clients' Internet traffic through this
  ###     always-on VM (home uplink, home public IP)
  ###   - --advertise-routes=192.168.1.0/24: expose the LAN where Proxmox
  ###     lives to the tailnet — adjust the subnet if your LAN differs
  ###   - --ssh: Tailscale SSH server on the tailnet IP only (port 22 of
  ###     the 100.x address; the regular sshd is untouched). Access is
  ###     decided by the `ssh` section of the tailnet policy file, which
  ###     must name tag:gateway in dst (autogroup:self only matches
  ###     user-owned devices) and list the allowed local accounts by name,
  ###     e.g. { "action": "check", "src": ["autogroup:member"],
  ###     "dst": ["tag:gateway"], "users": ["minegame", "root"] }.
  ###     No SSH keys to distribute: the tailnet identity is the credential.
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
    extraUpFlags = [ "--advertise-tags=tag:gateway" ];
    extraSetFlags = [
      "--advertise-exit-node"
      "--advertise-routes=192.168.1.0/24"
      "--ssh"
    ];
  };
}
