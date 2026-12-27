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
- The flake check runs in the Nix sandbox: no network, `HOME=$TMPDIR`. Use
  `file://` remotes, never GitHub.
- Check that a new spec can fail, for example against a stub that does
  nothing or the code from before the fix, and not only that it passes.
