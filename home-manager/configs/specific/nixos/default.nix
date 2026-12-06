{ inputs, ... }:

{
  ### Import expression for NixOS-integrated home-manager
  imports = [
    ./opencode.nix

    ### Prebuilt nix-index database (counterpart of the standalone
    ### config-module). Without it HM installs a plain `nix-index` whose
    ### `nix-locate` shadows the system's `nix-index-with-full-db` in PATH
    ### and fails with "database not found".
    inputs.nix-index-database.homeModules.nix-index
  ];
}
