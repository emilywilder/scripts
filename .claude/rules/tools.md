---
paths:
  - "bin/**"
  - "lib/**"
  - "manage.py"
---

# Writing or changing a tool

- `bin/<tool>`: mode 755, no extension. Name git helpers `git-<name>` so
  `git <name>` works. A PowerShell tool is `bin/<tool>.ps1`, because
  `pwsh -File` needs the extension on Windows.
- Name the platforms a tool runs on in a comment in its first 20 lines:
  `# platforms: linux macos windows`, or fewer. `manage.py` and the Nix package
  install only the tools for their platform, and `manage.py` stops if the
  comment is missing.
- A Windows tool must be Python or PowerShell. `manage.py` writes its `.cmd`
  launcher; for another language, add the command to `WINDOWS_COMMANDS`.
- Private helpers go in `lib/<tool>/`, mode 644, and are run or imported, never
  executed directly. A tool finds them from its own resolved path
  (`${0:A:h:h}/lib/<tool>/` in zsh), so the same code works from a checkout,
  an installed copy and the Nix store. Don't hard-code an install location.
- zsh tools use `prog=${0:t}` in messages, and take `help` as well as `-h` and
  `--help`.
- A new runtime dependency goes in `runtimeDeps` in `package.nix` and in the
  "Needs" column of the README table.
- A new tool gets a row in the README table and a spec in `tests/spec/`, or
  Pester tests in `tests/` if it's PowerShell. The installer picks up
  everything in `bin/` and `lib/` by itself.
- `manage.py` uses only the standard library and supports Python 3.8 and newer.
- Keep tests out of the tools: no built-in `selftest` commands. Rehearsals and
  checks live in the specs.
