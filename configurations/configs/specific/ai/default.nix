{
  lib,
  config,
  pkgs,
  ...
}:

{
  ### Install specific package for AI tools (for desktop and CLI)
  environment.systemPackages =
    ### opencode stays on unstable (newer than nixpkgs-main)
    (with pkgs.pkgsUnstable; [
      opencode
    ])
    ++ (with pkgs; [
      mcp-nixos

      nur.repos.minegameYTB.rea-ghidra
    ])
    ++ (lib.optionals config.services.xserver.enable (with pkgs.pkgsPr; [ claude-desktop ]));
}
