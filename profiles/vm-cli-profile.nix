{ ... }:

{
  ### Import nix expression for vm-cli
  imports = [
    ### Core
    ../configurations/hardware-configuration/machines/vm/hardware-configuration.nix
    ../configurations/hardware-configuration/specific/intel-firmware.nix
    ../configurations/configs/networking
    ../configurations/configs/system/tmp-on-tmpfs.nix
    ../configurations/configs/specific/desktop/x11.nix # for kmscon config

    ### Vm specific option
    ../configurations/configs/specific/vm/guest/qemu-kvm-guest.nix
    ../configurations/configs/specific/vm/guest/systemd-boot.nix

    ### Services
    #../configurations/configs/system/services/nix-channel-rm-dirs.nix

    ### Server specific
    ../configurations/configs/specific/vm/guest/openssh.nix
    ### Tailscale is not enabled on CLI VM presets: the dedicated
    ### vm-tailscale-gateway handles exit node + subnet routing, so these
    ### VMs are reached through its advertised subnet route.

    ### Other
    ../configurations/hardware-configuration/specific/swap.nix
    ../configurations/config-modules
  ];

  ### Disable sleep states on VMs
  ### The guest has no control over host suspend — when the host suspends,
  ### virtual disks freeze mid-I/O. ZFS is especially sensitive to this
  ### (pool gets suspended, requires reboot). Override per-host if needed.
  systemd.sleep.settings.Sleep = {
    AllowSuspend = "no";
    AllowHibernation = "no";
    AllowHybridSleep = "no";
    AllowSuspendThenHibernate = "no";
  };
}
