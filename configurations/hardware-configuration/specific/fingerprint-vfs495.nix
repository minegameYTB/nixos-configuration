{ pkgs, ... }:

let
  driver = pkgs.pkgsConfig.libfprint-2-tod1-vfs495;
in
{
  ### Validity VFS495 fingerprint reader (USB 138a:003f), hp-probook only.
  ### Phase 1: fprintd is fully preconfigured to discover the reader
  ### through the VFS495 TOD driver (tod.enable + tod.driver, whose
  ### passthru.driverPath makes the NixOS module point
  ### FP_TOD_DRIVERS_DIR at the module), so enrollment and verification
  ### can be tested on the hardware. PAM integration stays off
  ### (enablePam = false): login, sudo and the lock screen keep using
  ### the password only. See doc/fingerprint-vfs495.md for the audit
  ### summary, the test protocol and the criteria for enabling PAM.
  services.fprintd = {
    enable = true;
    enablePam = false;
    tod = {
      enable = true;
      inherit driver;
    };
  };

  ### Generate the HP-derived commands.bin at runtime into a root-only
  ### state directory instead of shipping it in the world-readable Nix
  ### store. The recipe script MD5/SHA-256-checks the SoftPaq before
  ### extracting anything. UMask + StateDirectoryMode keep the result
  ### 0600. No diagnostics directory is created and no VFS495_DIAG_DIR /
  ### FP_DEVICE_EMULATION is set anywhere (audit findings D1/E1/E2).
  systemd.services.vfs495-commands = {
    description = "Generate VFS495 fingerprint driver command file";
    before = [ "fprintd.service" ];
    requiredBy = [ "fprintd.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      StateDirectory = "vfs495-driver";
      StateDirectoryMode = "0700";
      UMask = "0077";
      ExecStart = "${pkgs.python3}/bin/python3 ${driver}/share/vfs495-driver/recipe/build-commands.py ${driver}/share/vfs495-driver/sp84530.tar /var/lib/vfs495-driver/commands.bin";
    };
  };

  ### Pin the command file path in fprintd's environment (the driver
  ### default is patched to the same path; this makes the wiring
  ### explicit and visible in `systemctl show fprintd -p Environment`).
  systemd.services.fprintd.environment.VFS495_COMMANDS =
    "/var/lib/vfs495-driver/commands.bin";
}
