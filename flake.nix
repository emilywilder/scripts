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

      # The specs, run against the built package rather than the checkout
      checks = forAllSystems (pkgs: {
        default =
          pkgs.runCommand "scripts-specs"
            {
              src = nixpkgs.lib.fileset.toSource {
                root = ./.;
                fileset = ./tests;
              };
              nativeBuildInputs = [
                pkgs.shellspec
                pkgs.zsh
                pkgs.git
                pkgs.git-filter-repo
                pkgs.coreutils
                pkgs.findutils
              ];
            }
            ''
              export HOME=$TMPDIR
              cp -r $src/tests tests
              chmod -R u+w tests
              SCRIPTS_BIN=${scriptsFor pkgs}/bin shellspec -c tests --no-color
              touch $out
            '';

        # The installer's tests, including that every tool names its platforms
        manage =
          pkgs.runCommand "scripts-manage-tests"
            {
              src = nixpkgs.lib.fileset.toSource {
                root = ./.;
                fileset = nixpkgs.lib.fileset.unions [
                  ./bin
                  ./lib
                  ./manage.py
                  ./tests
                ];
              };
              nativeBuildInputs = [ pkgs.python3 ];
            }
            ''
              export HOME=$TMPDIR
              python3 $src/tests/test_manage.py
              python3 $src/tests/test_gem_engine.py
              touch $out
            '';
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
