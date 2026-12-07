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
      nixd

      ### LSP servers (also used by opencode)
      bash-language-server
      gopls
      lua-language-server
      marksman
      pyright
      rust-analyzer
      typescript-language-server
      yaml-language-server

      nur.repos.minegameYTB.rea-ghidra
    ])
    ++ (lib.optionals config.services.xserver.enable (with pkgs.pkgsPr; [ claude-desktop ]));
}
