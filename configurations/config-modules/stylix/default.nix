{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:

{
  ### Import stylix module
  imports = [ inputs.stylix.nixosModules.stylix ];

  ### Skip the gtksourceview 4/5 test-suite, only where stylix patches the
  ### package (stylix.targets.gtksourceview injects base16-stylix.xml, which
  ### changes the derivation hash so it is never a binary-cache hit and is
  ### always built locally). Its checkPhase runs the tests under xvfb-run and
  ### `test-region` intermittently aborts with "cannot open display: :99"
  ### (Xvfb not ready yet), which blocks the whole nixos-rebuild through
  ### virt-manager -> system-path -> toplevel.
  nixpkgs.overlays = lib.mkIf config.stylix.enable [
    (self: super: {
      gtksourceview4 = super.gtksourceview4.overrideAttrs (oldAttrs: {
        doCheck = false;
      });

      gtksourceview5 = super.gtksourceview5.overrideAttrs (oldAttrs: {
        doCheck = false;
      });
    })
  ];

  ### Stylix config (enable follows GNOME activation)
  stylix = {
    enable = config.services.desktopManager.gnome.enable;
    image = "${inputs.dotfiles-minegameYTB}/wallpapers/Custom/john-tree.png";
    polarity = "dark";
    fonts = {
      sansSerif = {
        package = pkgs.adwaita-fonts;
        name = "Adwaita Sans";
      };
      serif = {
        package = pkgs.adwaita-fonts;
        name = "Adwaita Sans";
      };
      monospace = {
        package = pkgs.adwaita-fonts;
        name = "Adwaita Mono";
      };
      sizes.applications = 11;
    };
    #base16Scheme = "${pkgs.base16-schemes}/share/themes/gruvbox-dark-hard.yaml";
    ### AOSP cursors from my nurpkgs repo. Stylix installs the package
    ### system-wide and derives GTK (gtk.cursorTheme), GDM and the
    ### XCURSOR_* session variables from it — the session-visible
    ### gnome-shell value lives in the desktop dconf settings.
    cursor = {
      package = pkgs.nur.repos.minegameYTB.theme.aosp-cursors;
      name = "aosp-cursors";
      ### Xcursor keeps the closest size the theme ships (18/24/30/...): 21 is
      ### the highest request that still lands on the 18 px step — 22 and
      ### above snap back to 24 px, i.e. the previous size.
      size = 21;
    };
    autoEnable = false;
    overlays.enable = true;
    targets = {
      gnome.enable = true;
      gnome-text-editor.enable = true;
      gtk.enable = true;
      gtksourceview.enable = true;
      qt.enable = true;
      fontconfig.enable = true;
      console.enable = true;
      plymouth = {
        enable = true;
        logoAnimated = false;
      };
    };
  };

  ### Patch gnome-shell (disable dark mode option)
  #nixpkgs.overlays = [
  #  (self: super: {
  #    gnome-shell = super.gnome-shell.overrideAttrs (oldAttrs: {
  #      patches = (oldAttrs.patches or [ ]) ++ [
  #        "${inputs.stylix}/modules/gnome/shell_remove_dark_mode.patch"
  #      ];
  #    });
  #  })
  #];
}
