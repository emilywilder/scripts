---
paths:
  - "bin/**"
  - "lib/**"
  - "install.zsh"
---

# Writing or changing a tool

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
