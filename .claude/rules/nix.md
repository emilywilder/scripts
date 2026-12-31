---
paths:
  - "package.nix"
  - "flake.nix"
  - "flake.lock"
---

# Nix packaging

- The package installs with `manage.py`, so it has the same layout and platform
  filter as an installed copy.
- The package puts `runtimeDeps` on `PATH` by inserting a `path=(…)` line as
  line 2 of each zsh script, not with `makeWrapper`. A bash wrapper would
  change `$0`, which the tools use to find their helpers and each other, and
  `git-email-migrate` runs its siblings with `zsh -- <path>`.
- `flake.lock` is committed.
