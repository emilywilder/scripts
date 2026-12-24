{
  lib,
  stdenvNoCC,
  version ? "0-unstable",
  zsh,
  python3,
  git,
  git-filter-repo,
  gnutar,
  xz,
  coreutils,
  gnugrep,
  gnused,
}:

let
  # Everything the tools call. Put on PATH inside each zsh script rather than
  # with makeWrapper: a (bash) wrapper would change $0, which the tools use to
  # find their helpers and each other, and git-email-migrate runs its siblings
  # with `zsh -- <path>`.
  runtimeDeps = [
    zsh
    python3
    git
    git-filter-repo
    gnutar
    xz
    coreutils
    gnugrep
    gnused
  ];
  binPath = lib.concatMapStringsSep " " (p: "${lib.getBin p}/bin") runtimeDeps;
in
stdenvNoCC.mkDerivation {
  pname = "scripts";
  inherit version;

  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./bin
      ./lib
    ];
  };

  # for patchShebangs
  buildInputs = [
    zsh
    python3
  ];

  dontConfigure = true;
  dontBuild = true;

  # The same layout install.zsh makes: bin/<tool> and lib/<tool>/
  installPhase = ''
    runHook preInstall
    install -Dm755 -t $out/bin bin/*
    mkdir -p $out/lib
    cp -r lib/. $out/lib/
    find $out/lib -type f -exec chmod 644 {} +
    runHook postInstall
  '';

  # After patchShebangs: line 2 of each zsh tool puts its dependencies first on PATH
  postFixup = ''
    for f in $out/bin/*; do
      if head -n 1 "$f" | grep -q zsh; then
        sed -i '1a path=(${binPath} $path)' "$f"
      fi
    done
  '';

  meta = {
    description = "Standalone command-line tools: git-stash-backup, git-email-migrate, git-find-by-remote";
    homepage = "https://github.com/emilywilder/scripts";
    platforms = lib.platforms.unix;
  };
}
