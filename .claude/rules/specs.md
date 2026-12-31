---
paths:
  - "tests/**"
---

# Writing and running specs

- Specs run the tools as processes from `$BIN`, which is this checkout's `bin/`
  or `$SCRIPTS_BIN`. Every spec must pass for all three: the checkout, an
  installed copy, and the Nix package.
- Use `make_temp` from `spec_helper.sh` for each fixture. It sets a throwaway
  `GIT_CONFIG_GLOBAL`, so the user's signing, hooks and aliases never apply.
- Use `file://` remotes, never GitHub: the flake check has no network.
- `test_manage.py` tests `manage.py` with `unittest`, because ShellSpec doesn't
  run on Windows. It passes the platform in, so every platform's rules are
  tested everywhere; skip a test only when it needs the real platform.
- `test_gem_engine.py` tests `gem_engine.py`'s message and path rules with `unittest`,
  without git; the specs cover them on real repos.
- A PowerShell tool gets Pester tests in `tests/<tool>.Tests.ps1` instead of a
  spec. Fake the programs it runs with functions of the same name, so the tests
  run on any platform.
