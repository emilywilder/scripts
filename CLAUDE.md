# CLAUDE.md

Standalone command-line tools, installed by copying (`manage.py`) or as one
Nix package (`package.nix`, used by nixfiles through `overlays.default`).
README.md covers what each tool does and how to install and test them; this
file covers how to change them.

This file holds what applies to every change. Rules for one part of the repo
live in `.claude/rules/` and load only when you work on files they cover:

| Rule | Loads for |
| --- | --- |
| `tools.md` | `bin/`, `lib/`, `manage.py`: writing or changing a tool |
| `specs.md` | `tests/`: writing and running specs |
| `nix.md` | `package.nix`, `flake.nix`, `flake.lock`: packaging |
| `git-email-migrate.md` | `git-email-migrate`, its engine and its specs |

## What belongs here

- A tool that runs as its own process: an executable in `bin/`, any language,
  no build step.
- Not here: shell config or functions that must change the calling shell (those
  go in dotfiles), or a tool big enough to need its own packaging or
  dependencies (those get their own repo, as git-forkmap and dsc-depgraph do).

## Before committing

- Run `just test` (ShellSpec in the dev shell) and `just check`
  (`nix flake check`: builds the package, runs the specs against it, and runs
  the `manage.py` and `gem_engine.py` tests). Both need Nix; `just test-manage`
  works on Windows, and `just test-engine` anywhere with Python.
- For a PowerShell tool, also run `just test-pwsh`, which neither covers.
- When a tool's commands, file names or install steps change, say so: the
  README, and for some tools a runbook, need updating too.

## Repo conventions

- No license file. Don't add one.
