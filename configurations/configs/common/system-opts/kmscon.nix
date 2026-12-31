{ lib, properties, ... }:

{
  ### Userspace KMS console (replaces kernel VT): renders TrueType fonts,
  ### Nerd Font glyphs and ANSI colors so starship looks the same as in a
  ### graphical terminal instead of falling back to the kernel bitmap font.
  ### The font package is already in fonts.packages (system-opts/fonts.nix).
  services.kmscon = {
    enable = true;
    useXkbConfig = true;
    config = {
      font-name = "JetBrainsMono Nerd Font Mono";
      font-size = 14;
      term = "xterm-256color";
    };
  };

  ### Same default keyboard layout on every machine: some profiles (e.g.
  ### vm-tailscale-gateway) do not import desktop/x11.nix, so the xserver
  ### xkb layout defaulted to "us" (also consumed by kmscon's useXkbConfig).
  services.xserver.xkb.layout = lib.mkDefault properties.x11KeyMap;
}
