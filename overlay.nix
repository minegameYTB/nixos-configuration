{
  system,
  inputs,
  nixpkgsConfig,
  rev,
  branch,
  repoUrl,
  self,
  ...
}:

### autocomplete with inputs in early step here to avoid repeat "inputs.[...].args"
with inputs;
{
  ### Single nixpkgs import: when `pkgs` is not passed to nixosSystem (see
  ### lib/machine.nix / iso/common.nix), the nixpkgs module imports
  ### nixpkgs-main once with this config + the overlays below, instead of the
  ### former bare import followed by a full re-import via appendOverlays
  ### (double evaluation).
  nixpkgs.config = nixpkgsConfig;

  nixpkgs.overlays =
    ### Extend pkgs with nur namespace
    [ nur.overlays.default ]

    ### Custom extend of pkgs or replacing pkgs by other
    ++ (
      let
        ### Capture flake self before inner overlay shadows it
        flake = self;
      in
      [
        (self: super: rec {
          #nur = import inputs.nur {
          #  nurpkgs = pkgsUnstable;
          #  pkgs = pkgsUnstable;
          #};

          ### Extend pkgs namespace here
          # inject pkgs-<release> in pkgs namespace instead of pkgsExtra variable
          pkgsUnstable = import nixpkgs-unstable {
            inherit system;
            config = nixpkgsConfig;
            overlays = [ ];
          };
          pkgs2511 = nixpkgs-25-11.legacyPackages.${system};
          pkgsPr = import nixpkgs-pr {
            inherit system;
            config = nixpkgsConfig;
            overlays = [ ];
          };
          pkgsMaster = import nixpkgs-master {
            inherit system;
            config = nixpkgsConfig;
            overlays = [ ];
          };
          ### Config packages namespace — delegates to pkgs/default.nix
          pkgsConfig = super.callPackage ./pkgs/default.nix {
            flakePath = flake.outPath;
            buildDate = builtins.substring 0 8 flake.lastModifiedDate;
            inherit rev branch repoUrl;
          };

          ### Replace packages here
          ### Force use gh from unstable (on system level)
          #gh = inputs.nixpkgs-unstable.legacyPackages.${super.stdenv.hostPlatform.system}.gh;
        })
      ]
    );
}
