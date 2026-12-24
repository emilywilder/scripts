# shellcheck shell=sh

Describe 'git-email-migrate'
  ENGINE="$BIN/../lib/git-email-migrate/gem_engine.py"

  setup() {
    make_temp
    export GEM_WORK="$T/work" TMPDIR="$T"
    unset GEM_ENGINE GEM_STASH_SCRIPT
    new_repo "$T/repo"
  }
  BeforeEach 'setup'
  AfterEach 'remove_temp'

  # copy_tool DIR: a copy of the script alone in DIR
  copy_tool() { mkdir -p "$1" && cp "$BIN/git-email-migrate" "$1/"; }

  It 'passes its selftest'
    When run "$BIN/git-email-migrate" selftest
    The status should be success
    The output should include 'SELFTEST PASSED'
    The error should be defined
  End

  Describe 'finds gem_engine.py'
    # 'scan' needs the engine but no settings, and changes nothing
    scan() { "$1" scan "$T/repo"; }

    It 'in ../lib/git-email-migrate/, as installed'
      layout() {
        copy_tool "$T/a/bin" && mkdir -p "$T/a/lib/git-email-migrate" &&
          cp "$ENGINE" "$T/a/lib/git-email-migrate/" && scan "$T/a/bin/git-email-migrate"
      }
      When run layout
      The status should be success
      The output should be present
      The error should be defined
    End

    It 'next to the script'
      layout() { copy_tool "$T/b" && cp "$ENGINE" "$T/b/" && scan "$T/b/git-email-migrate"; }
      When run layout
      The status should be success
      The output should be present
      The error should be defined
    End

    It 'where GEM_ENGINE says'
      layout() { copy_tool "$T/c" && GEM_ENGINE="$ENGINE" scan "$T/c/git-email-migrate"; }
      When run layout
      The status should be success
      The output should be present
      The error should be defined
    End

    It 'or says where it looked'
      layout() { copy_tool "$T/d/bin" && scan "$T/d/bin/git-email-migrate"; }
      When run layout
      The status should be failure
      The error should include "gem_engine.py not found; looked in: $T/d/lib/git-email-migrate/gem_engine.py, $T/d/bin/gem_engine.py"
    End

    It 'or names a missing GEM_ENGINE'
      layout() { copy_tool "$T/e" && GEM_ENGINE="$T/nope.py" scan "$T/e/git-email-migrate"; }
      When run layout
      The status should be failure
      The error should include "gem_engine.py not found at $T/nope.py (from GEM_ENGINE)"
    End
  End

  Describe 'finds git-stash-backup'
    # selftest checks git-filter-repo, then the stash script, then the engine.
    # With no engine, getting to the engine check means the stash script was
    # found. PATH holds only what those checks need, so no installed copy of
    # git-stash-backup can be picked up by accident.
    bare_path() {
      mkdir -p "$T/tools"
      for _t in zsh git git-filter-repo; do ln -s "$(command -v "$_t")" "$T/tools/$_t"; done
      printf '%s' "$T/tools"
    }
    selftest() { PATH="$1" zsh "$2" selftest; }

    It 'next to the script'
      layout() {
        copy_tool "$T/a" && cp "$BIN/git-stash-backup" "$T/a/" && selftest "$(bare_path)" "$T/a/git-email-migrate"
      }
      When run layout
      The status should be failure
      The error should include 'gem_engine.py not found'
    End

    It 'on PATH'
      layout() {
        copy_tool "$T/b" && mkdir -p "$T/onpath" && cp "$BIN/git-stash-backup" "$T/onpath/" &&
          selftest "$(bare_path):$T/onpath" "$T/b/git-email-migrate"
      }
      When run layout
      The status should be failure
      The error should include 'gem_engine.py not found'
    End

    It 'or says where it looked'
      layout() { copy_tool "$T/c" && selftest "$(bare_path)" "$T/c/git-email-migrate"; }
      When run layout
      The status should be failure
      The error should include "stash script not found at $T/c/git-stash-backup"
    End
  End
End

Describe 'git-email-migrate usage'
  It 'prints help on stdout and succeeds with -h'
    When run "$BIN/git-email-migrate" -h
    The status should be success
    The output should start with 'Usage: git-email-migrate'
  End

  It 'prints usage on stderr and exits 2 with no command'
    When run "$BIN/git-email-migrate"
    The status should eq 2
    The error should start with 'Usage: git-email-migrate'
  End
End
