# scripts

Standalone command-line tools: one command per tool, any language, no build
step. Shell configuration and functions that have to run inside the shell
live in [dotfiles](https://github.com/emilywilder/dotfiles) instead; tools that
need packaging of their own get their own repo.

## Tools

| Command | What it does | Platforms | Needs |
| ------- | ------------ | --------- | ----- |
| `git-stash-backup` | Back up every stash of a repo as a named patch, and restore them as real stashes, optionally through a git-filter-repo commit map. Also `git stash-backup`. | Linux, macOS | zsh, git, tar, xz |
| `git-email-migrate` | Replace old email addresses and names, and rename single files, in the history of all your repos, on every machine, keeping branches, stashes and worktrees. Run the tests on each machine first (Tests below). | Linux, macOS | zsh, git, git-filter-repo, python3 (3.8+), tar, `git-stash-backup` |
| `git-find-by-remote` | List the git repos in a folder whose remote URLs match (or with `-v`, don't match) a regex. Also `git find-by-remote`. | Linux, macOS | zsh, git, grep |
| `podman-update` | Update Scoop's podman and replace its WSL machine, unless the machine holds containers, volumes, secrets or images built locally. `-WhatIf` only says what it would do. | Windows | PowerShell 7.4+, Scoop, podman from Scoop |

Every command prints its usage with `-h`, and most do with no arguments too
(`podman-update` starts the update); the comment at the top of each file has
the details. In a checkout, `just list` shows the tools that run on this
platform and whether they are [installed](#without-nix).

Git also runs the tools whose names start with `git-` as subcommands, once they
are on your `PATH`: `git stash-backup restore …`.

## Layout

```
bin/<tool>          the command: executable, a shebang for its interpreter, and a
                    comment naming its platforms; no extension, except .ps1 for PowerShell
lib/<tool>/         private helper files a tool needs, if any
manage.py           installs, uninstalls and lists the tools
tests/              ShellSpec specs for the tools, Pester tests for the PowerShell
                    ones, and manage.py's own tests
```

A tool finds its helpers relative to itself in `../lib/<tool>/`, so the same
layout works from a checkout, an installed copy and the Nix package.
`git-email-migrate` is the only tool with helpers so far: `gem_engine.py`,
which git-filter-repo imports by that name.

## Install

### Without Nix

This needs Python 3.8 or newer.

```sh
git clone https://github.com/emilywilder/scripts.git
cd scripts
./manage.py install    # or: just install
```

On Windows, run `py -3 manage.py install` instead; `just install` is the same
on every platform, and needs PowerShell 7 on Windows.

It copies every tool that runs on this platform into `$XDG_BIN_HOME`
(`~/.local/bin` when that isn't set), and each tool's helpers into the
`lib/<tool>/` folder beside it. The files are copies, not symlinks, so the
installed tools don't change while you work in the checkout. Run it again after
pulling to update them.

```
manage.py install [-n] [-d DIR] [NAME...]         install or update
manage.py uninstall [-f] [-n] [-d DIR] [NAME...]  remove the installed copies
manage.py list [--all] [--files] [-d DIR]         list the tools and their status
  -d DIR  bin folder        -n  dry run        NAME  only these tools
  -f      also remove copies you've edited
  --all   include tools for other platforms
  --files show each tool's helper files and specs
```

`list` compares the copies in the bin folder with this checkout:

| Status | Meaning |
| ------ | ------- |
| `installed` | The same as this checkout. |
| `differs` | Not the same: older, newer, edited, a symlink, or missing a file. `install` replaces it. |
| `installed elsewhere` | Not in the bin folder, but another folder on `PATH` has a command with this name, such as the Nix package's. It isn't compared. |
| `not installed` | Not in the bin folder or on `PATH`. |
| `unsupported` | Doesn't run on this platform (only with `--all`). |

It uses color in a terminal, unless `NO_COLOR` is set.

It warns when the folder isn't on your `PATH`, or when another copy of a tool
comes earlier on `PATH` and would run instead.

On Windows, each tool also gets a `<tool>.cmd` launcher, which runs it with
`py -3` or `pwsh`. The launcher goes through cmd.exe, which gives `%`, `^` and
`&` in arguments a meaning of their own.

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

On a Nix host, a copy from `manage.py install` in `~/.local/bin` comes before
the Nix profile on `PATH`, so the copy runs instead of the Nix one.
`manage.py uninstall` removes it.

## Tests

The [ShellSpec](https://shellspec.info) specs in `tests/spec/` run against
`bin/` in this checkout, or against `$SCRIPTS_BIN` when that is set:

```sh
just test                            # this checkout (in the dev shell)
SCRIPTS_BIN=~/.local/bin just test   # an installed copy
just check                           # nix flake check: build the package, run the specs against it
just test-manage                     # manage.py's own tests; also on Windows
just test-engine                     # gem_engine.py's message and path rules, without git
just test-pwsh                       # the PowerShell tools' tests; also on Windows
```

The first three need Nix, so they run on Linux and macOS only. `just check`
includes the `manage.py` and `gem_engine.py` tests, but not the PowerShell ones.

`just test-pwsh` needs PowerShell 7.4 and [Pester](https://pester.dev) 5 or
newer. The tests use fake `scoop` and `podman` commands, so they run on any
platform and change nothing.

`tests/spec/git_email_migrate_migration_spec.sh` rehearses every phase of a
migration on throwaway repos, in order, then checks what each phase kept or
changed. Run it on every machine before a real migration: the first failure
names the phase or the check to look at.
