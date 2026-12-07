{
  lib,
  pkgs,
  ...
}:

let
  isX86_64 = pkgs.stdenvNoCC.hostPlatform.isx86_64;
  isAarch64 = pkgs.stdenvNoCC.hostPlatform.isAarch64;
in

{
  home.packages =
    (with pkgs; [
      vlc
      #amberol
      #pika-backup
      #warp
    ])
    ++ lib.optionals isX86_64 (
      (with pkgs; [
        discord
      ])
      ++ (with pkgs.pkgsUnstable; [
        ### deezer-enhanced is my upstream contribution, tracked on unstable
        deezer-enhanced
      ])
    )
    ++ lib.optionals isAarch64 (
      with pkgs;
      [
        legcord
      ]
    );
}
