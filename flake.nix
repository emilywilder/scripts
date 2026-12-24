{
  description = "Standalone command-line tools";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

  outputs =
    { self, nixpkgs, ... }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "x86_64-darwin"
        "aarch64-darwin"
      ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
      version = "0-unstable-${builtins.substring 0 8 (self.lastModifiedDate or "19700101")}";
      scriptsFor = pkgs: pkgs.callPackage ./package.nix { inherit version; };
    in
    {
      # pkgs.scripts, built with the nixpkgs of whoever applies the overlay
      overlays.default = final: prev: { scripts = scriptsFor final; };

      packages = forAllSystems (pkgs: rec {
        scripts = scriptsFor pkgs;
        default = scripts;
      });

      devShells = forAllSystems (pkgs: {
        default = pkgs.mkShellNoCC {
          packages = [
            pkgs.zsh
            pkgs.git
            pkgs.git-filter-repo
            pkgs.python3
            pkgs.shellspec
            pkgs.just
          ];
        };
      });

      formatter = forAllSystems (pkgs: pkgs.nixfmt-tree);
    };
}
