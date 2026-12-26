{ ... }:

{
  ### Import nix expression for hp-probook
  imports = [
    ### Core
    ../configurations/hardware-configuration/machines/hp-probook/hardware-configuration.nix
    ../configurations/hardware-configuration/specific/intel-firmware.nix
    # Validity VFS495 fingerprint reader, phase 1: fprintd enroll/verify
    # only, PAM disabled (see doc/fingerprint-vfs495.md)
    ../configurations/hardware-configuration/specific/fingerprint-vfs495.nix
    ../configurations/configs/networking
    ../configurations/configs/system/tmp-on-tmpfs.nix
    ../configurations/configs/specific/laptop/power-mgmt.nix

    ### X11 and desktop environment
    ../configurations/configs/specific/desktop/environment/gnome.nix
    ../configurations/configs/specific/desktop/sound.nix
    #../configurations/configs/specific/desktop/printer.nix
    ../configurations/configs/specific/desktop/browser
    ../configurations/hardware-configuration/specific/intel-graphics.nix

    ### Services
    #../configurations/configs/system/services/nix-channel-rm-dirs.nix

    ### Vm specific option
    ../configurations/configs/specific/vm/host/qemu-kvm-host.nix
    #../configurations/configs/specific/vm/host/vmware-workstation.nix

    ### Games specific
    ../configurations/configs/specific/desktop/games

    ### Other
    ../configurations/hardware-configuration/filesystem/zfs/sanoid.nix # Sanoid
    ../configurations/configs/specific/container
    ../configurations/hardware-configuration/specific/swap.nix
    ../configurations/configs/specific/ai

    ### NixOS configuration module (distant flake)
    ### import default.nix from this directory ↓
    ../configurations/config-modules

    ### Add lanzaboote (separate module)
    #../configurations/config-modules/lanzaboote
  ];

  ### Container subsystems enabled on this machine.
  ### Keep only what this machine needs (see containerSubsystems.* in
  ### configurations/configs/specific/container/*.nix).
  containerSubsystems = {
    nixos = false; # Declarative NixOS containers (containers.*)
    podman = true;
    nspawn = false; # nspawnctl (systemd-nspawn on ZFS)
  };
}
