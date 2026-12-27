---
paths:
  - "bin/git-email-migrate"
  - "bin/git-stash-backup"
  - "lib/git-email-migrate/**"
  - "tests/spec/git_email_migrate*"
  - "tests/spec/git_stash_backup*"
---

# git-email-migrate

- `gem_engine.py` must keep that file name: git-filter-repo callbacks import
  it from `GEM_ENGINE_DIR`. It uses only the standard library and supports
  Python 3.8 and newer.
- The script finds the engine in `../lib/git-email-migrate/`, then next to
  itself, or at `$GEM_ENGINE`. It finds `git-stash-backup` next to itself, then
  on `PATH`, or at `$GEM_STASH_SCRIPT`. The lookup specs cover each of these
  paths, so keep them in step.
- `prepare`, `reclone` and `cleanup` name work-in-progress branches through
  `wip_prefix` (`wip/<host>/<folder hash>/…`), so two clones of one repo on a
  machine never share a branch. Keep all three on it.
- `git_email_migrate_migration_spec.sh` runs the migration phases as examples
  in order, each building on the last. Don't run it with `--random` or in
  parallel.
- The Git email migration runbook (a Claude Doc) documents its commands, file
  names and install steps, and runs it as `git email-migrate`. When those
  change, say so: the runbook needs updating too.
