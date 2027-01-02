{ lib, properties, ... }:

{
  ### Userspace KMS console (replaces kernel VT): renders TrueType fonts,
  ### Nerd Font glyphs and ANSI colors so starship looks the same as in a
  ### graphical terminal instead of falling back to the kernel bitmap font.
  ### The font package is already in fonts.packages (system-opts/fonts.nix).
  ### On GNOME the stylix kmscon target sets the palette and overrides
  ### font-name/font-size; we keep its palette but force the Nerd Font and
  ### size below (Adwaita Mono lacks many prompt glyphs and falls back to
  ### Unifont/emoji fonts that kmscon renders poorly).
  services.kmscon = {
    enable = true;
    useXkbConfig = true;
    config = {
      font-name = lib.mkForce "JetBrainsMono Nerd Font Mono";
      ### 18 px is comfortable on the 1920x1080 laptop and external displays
      ### (~213x60 cells). mkForce so stylix's kmscon target (which sets
      ### fonts.sizes.terminal, 11 px — unreadably small in pixels) does not
      ### override it. Avoid 0 (auto-detect): its 40-line minimum yields 27 px
      ### on 1080p, which is way too large.
      font-size = lib.mkForce 18;
      ### External + laptop displays: render the same cols/rows on both and
      ### scale up the font on the larger/high-DPI screen accordingly.
      multi-monitor = "scaled";
      term = "xterm-256color";
    };
  };

  ### Same default keyboard layout on every machine: some profiles (e.g.
  ### vm-tailscale-gateway) do not import desktop/x11.nix, so the xserver
  ### xkb layout defaulted to "us" (also consumed by kmscon's useXkbConfig).
  services.xserver.xkb.layout = lib.mkDefault properties.x11KeyMap;
}
