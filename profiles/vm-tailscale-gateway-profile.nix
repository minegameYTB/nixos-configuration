{ ... }:

{
  ### Import nix expression for the dedicated Tailscale gateway VM
  imports = [
    ### Core
    ../configurations/hardware-configuration/machines/vm/hardware-configuration.nix
    ../configurations/hardware-configuration/specific/intel-firmware.nix
    ../configurations/configs/networking
    ../configurations/configs/system/tmp-on-tmpfs.nix

    ### Vm specific option
    ../configurations/configs/specific/vm/guest/qemu-kvm-guest.nix
    ../configurations/configs/specific/vm/guest/systemd-boot.nix
    ../configurations/configs/specific/vm/guest/openssh.nix

    ### Services
    ### Tailscale exit node + subnet router enabled by default
    ../configurations/configs/networking/tailscale-gateway.nix

    ### NixOS configuration module (distant flake)
    ### import default.nix from this directory ↓
    ../configurations/config-modules
  ];

  ### Disable sleep states on VMs
  ### The guest has no control over host suspend — when the host suspends,
  ### virtual disks freeze mid-I/O. Override per-host if needed.
  systemd.sleep.settings.Sleep = {
    AllowSuspend = "no";
    AllowHibernation = "no";
    AllowHybridSleep = "no";
    AllowSuspendThenHibernate = "no";
  };
}
