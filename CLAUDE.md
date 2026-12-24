# CLAUDE.md

Standalone command-line tools, installed by copying (`install.zsh`) or as one
Nix package (`package.nix`, used by nixfiles through `overlays.default`).
README.md covers what each tool does and how to install and test them; this
file covers how to change them.

## What belongs here

- A tool that runs as its own process: an executable in `bin/`, any language,
  no build step.
- Not here: shell config or functions that must change the calling shell (those
  go in dotfiles), or a tool big enough to need its own packaging or
  dependencies (those get their own repo, as git-forkmap and dsc-depgraph do).

## Adding or changing a tool

- `bin/<tool>`: mode 755, no extension, a `#!/usr/bin/env <interpreter>`
  shebang. Name git helpers `git-<name>` so `git <name>` works.
- Private helpers go in `lib/<tool>/`, mode 644, and are run or imported, never
  executed directly. A tool finds them from its own resolved path
  (`${0:A:h:h}/lib/<tool>/` in zsh), so the same code works from a checkout,
  an installed copy and the Nix store. Don't hard-code an install location.
- zsh tools:
  - Start with `emulate -R zsh`, not `-L`: they are scripts, not functions.
  - Stop with `exit`, never a top-level `return`.
  - Use `prog=${0:t}` in messages.
  - `-h`, `--help` and `help` print usage on stdout and exit 0. Misuse prints
    it on stderr and exits 2.
- A new runtime dependency goes in `runtimeDeps` in `package.nix` and in the
  "Needs" column of the README table.
- A new tool gets a row in the README table and a spec in `tests/spec/`. The
  installer picks up everything in `bin/` and `lib/` by itself.
- Keep tests out of the tools: no built-in `selftest` commands. Rehearsals and
  checks live in the specs.

## Nix packaging

- The package puts `runtimeDeps` on `PATH` by inserting a `path=(…)` line as
  line 2 of each zsh script, not with `makeWrapper`. A bash wrapper would
  change `$0`, which the tools use to find their helpers and each other, and
  `git-email-migrate` runs its siblings with `zsh -- <path>`.
- `flake.lock` is committed. nixfiles pins this repo as a flake input, so a
  change reaches the hosts only after it is pushed and nixfiles' lock is
  updated.

## Tests

- Run `just test` (ShellSpec in the dev shell) and `just check`
  (`nix flake check`: builds the package and runs the specs against it) before
  committing.
- Specs run the tools as processes from `$BIN`, which is this checkout's `bin/`
  or `$SCRIPTS_BIN`. Every spec must pass for all three: the checkout, an
  installed copy, and the Nix package.
- Use `make_temp` from `spec_helper.sh` for each fixture. It sets a throwaway
  `GIT_CONFIG_GLOBAL`, so the user's signing, hooks and aliases never apply.
- The flake check runs in the Nix sandbox: no network, `HOME=$TMPDIR`. Use
  `file://` remotes, never GitHub.
- `git_email_migrate_migration_spec.sh` runs the migration phases as examples
  in order, each building on the last. Don't run it with `--random` or in
  parallel.
- Check that a new spec can fail, for example against a stub that does
  nothing, and not only that it passes.

## git-email-migrate

- `gem_engine.py` must keep that file name: git-filter-repo callbacks import
  it from `GEM_ENGINE_DIR`. It uses only the standard library and supports
  Python 3.8 and newer.
- The script finds the engine in `../lib/git-email-migrate/`, then next to
  itself, or at `$GEM_ENGINE`. It finds `git-stash-backup` next to itself, then
  on `PATH`, or at `$GEM_STASH_SCRIPT`. The lookup specs cover each of these
  paths, so keep them in step.
- The Git email migration runbook (a Claude Doc) documents its commands, file
  names and install steps. When those change, say so: the runbook needs
  updating too.

## Repo conventions

- Indentation follows `.editorconfig`: 2 spaces for zsh, specs and Nix, 4
  elsewhere.
- Commits are signed and use gitmoji conventional subjects, such as
  `feat: ✨ …`, `fix: 🐛 …`, `test: ✅ …` and `refactor: ♻️ …`, with an
  optional scope as in `feat(nix): ✨ …`.
- Don't push; the owner publishes to GitHub.
- No license file. Don't add one.
