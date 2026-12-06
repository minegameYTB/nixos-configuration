{
  lib,
  overlay,
  home-manager,
  defaultArch ? "x86_64-linux",
  pkgsPatched,
  specialArgs,
  homeManagerConfig,
  rev,
  branch,
  ...
}:

let
  mkMachine =
    {
      hostname,
      profile,
      fs,
      extraModules ? [ ],
      arch ? defaultArch,
      usePatched ? false,
      userOverrides ? { },
      withHomeManager ? true,
    }:
    let
      ### Pass pkgs only for the patched variant: the patched tree must be the
      ### nixpkgs source. Otherwise pass null so the nixpkgs module performs a
      ### single import of nixpkgs-main with config + overlays — the former
      ### bare pkgsFor import was re-imported in full by appendOverlays
      ### (double evaluation, no store impact but pure eval cost).
      machinePkgs = if usePatched then pkgsPatched arch else null;
    in
    lib.nixosSystem {
      system = arch;
      pkgs = machinePkgs;
      specialArgs = specialArgs arch // {
        inherit userOverrides branch rev;
      };
      modules = [
        ../configurations/configuration.nix

        profile
        fs

        (overlay arch)

        { networking.hostName = hostname; }
      ]
      ++ lib.optionals usePatched [
        ### nixpkgs.pkgs is set ⇒ nixpkgs.config must stay empty (assertion of
        ### the nixpkgs module); allowUnfree is already baked into pkgsPatched.
        { nixpkgs.config = lib.mkForce { }; }
      ]
      ++ lib.optionals withHomeManager [
        home-manager.nixosModules.home-manager
        (homeManagerConfig arch)
      ]
      ++ extraModules;
    };
in
{
  inherit mkMachine;
}
