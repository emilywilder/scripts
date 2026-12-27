# CLAUDE.md

Standalone command-line tools, installed by copying (`install.zsh`) or as one
Nix package (`package.nix`, used by nixfiles through `overlays.default`).
README.md covers what each tool does and how to install and test them; this
file covers how to change them.

This file holds what applies to every change. Rules for one part of the repo
live in `.claude/rules/` and load only when you work on files they cover:

| Rule | Loads for |
| --- | --- |
| `tools.md` | `bin/`, `lib/`, `install.zsh`: writing or changing a tool |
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
  (`nix flake check`: builds the package and runs the specs against it).
- When a tool's commands, file names or install steps change, say so: the
  README, and for some tools a runbook, need updating too.

## Repo conventions

- Indentation follows `.editorconfig`: 2 spaces for zsh, specs and Nix, 4
  elsewhere. `.gitattributes` keeps every text file LF.
- Commits are signed and use gitmoji conventional subjects, such as
  `feat: ✨ …`, `fix: 🐛 …`, `test: ✅ …` and `refactor: ♻️ …`, with an
  optional scope as in `feat(nix): ✨ …`.
- Don't push; the owner publishes to GitHub.
- No license file. Don't add one.
