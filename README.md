# scripts

Standalone command-line tools: one command per tool, any language, no build
step. Shell configuration and functions that have to run inside the shell
live in [dotfiles](https://github.com/emilywilder/dotfiles) instead; tools that
need packaging of their own get their own repo.

## Tools

| Command | What it does | Needs |
| ------- | ------------ | ----- |
| `git-stash-backup` | Back up every stash of a repo as a named patch, and restore them as real stashes, optionally through a git-filter-repo commit map. Also `git stash-backup`. | zsh, git, tar, xz |
| `git-email-migrate` | Replace old email addresses and names in the history of all your repos, on every machine, keeping branches, stashes and worktrees. Run the tests on each machine first (Tests below). | zsh, git, git-filter-repo, python3 (3.8+), tar, `git-stash-backup` |
| `git-find-by-remote` | List the git repos in a folder whose remote URLs match (or with `-v`, don't match) a regex. Also `git find-by-remote`. | zsh, git, grep |

Every command prints its usage with `-h` (or with no arguments); the comment at
the top of each file has the details. In a checkout, `just list` shows each tool
with its helper files and specs, and the language of each file.

Because each name starts with `git-`, git also runs it as a subcommand once it
is on your `PATH`: `git stash-backup restore …`.

## Layout

```
bin/<tool>          the command: executable, no extension, a shebang for its interpreter
lib/<tool>/         private helper files a tool needs, if any
tests/              ShellSpec specs
```

A tool finds its helpers relative to itself in `../lib/<tool>/`, so the same
layout works from a checkout, an installed copy and the Nix package.
`git-email-migrate` is the only tool with helpers so far: `gem_engine.py`,
which git-filter-repo imports by that name.

## Install

### Without Nix

```sh
git clone https://github.com/emilywilder/scripts.git
cd scripts
./install.zsh          # or: just install
```

`install.zsh` copies every tool into `$XDG_BIN_HOME` (`~/.local/bin` when that
isn't set), and each tool's helpers into the `lib/<tool>/` folder beside it.
The files are copies, not symlinks, so the installed tools don't change while
you work in the checkout. Run it again after pulling to update them.

```
./install.zsh [-n] [-d DIR] [NAME...]          install or update
./install.zsh -u [-f] [-n] [-d DIR] [NAME...]  uninstall
  -d DIR  bin folder        -n  dry run        NAME  only these tools
  -u      uninstall         -f  with -u, also remove copies you've edited
```

It warns when the folder isn't on your `PATH`, or when another copy of a tool
comes earlier on `PATH` and would run instead.

### With Nix

```sh
nix profile install github:emilywilder/scripts    # all tools on PATH
nix shell github:emilywilder/scripts -c git-email-migrate -h
```

From a flake (as [nixfiles](https://github.com/emilywilder/nixfiles) does),
add the input and apply its overlay, which provides `pkgs.scripts`:

```nix
inputs.scripts = {
  url = "github:emilywilder/scripts";
  inputs.nixpkgs.follows = "nixpkgs";
};
# …
nixpkgs.overlays = [ inputs.scripts.overlays.default ];
home.packages = [ pkgs.scripts ];
```

The package puts each tool's dependencies (git, git-filter-repo, python3,
tar, xz, …) first on the tool's own `PATH`, so nothing else needs installing.

On a Nix host, a copy from `install.zsh` in `~/.local/bin` comes before the
Nix profile on `PATH`, so the copy runs instead of the Nix one.
`install.zsh -u` removes it.

## Tests

The [ShellSpec](https://shellspec.info) specs in `tests/spec/` run against
`bin/` in this checkout, or against `$SCRIPTS_BIN` when that is set:

```sh
just test                            # this checkout (in the dev shell)
SCRIPTS_BIN=~/.local/bin just test   # an installed copy
just check                           # nix flake check: build the package, run the specs against it
```

`tests/spec/git_email_migrate_migration_spec.sh` rehearses every phase of a
migration on throwaway repos, in order, then checks what each phase kept or
changed. Run it on every machine before a real migration: the first failure
names the phase or the check to look at.
