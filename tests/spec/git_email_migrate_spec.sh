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
    # 'reclone' reads the settings, then checks for the stash script, then
    # stops for want of a folder to search. So "give one or more folders"
    # means the stash script was found. PATH holds only what gets that far,
    # so no installed copy of git-stash-backup can be picked up by accident.
    bare_path() {
      mkdir -p "$T/tools"
      for _t in zsh git python3; do ln -s "$(command -v "$_t")" "$T/tools/$_t"; done
      printf '%s' "$T/tools"
    }
    reclone() {
      mkdir -p "$GEM_WORK"
      printf '%s\n' "old_emails=( 'old@example.com' )" "new_email='new@example.net'" > "$GEM_WORK/config.zsh"
      PATH="$1" GEM_ENGINE="$ENGINE" zsh "$2" reclone
    }

    It 'next to the script'
      layout() {
        copy_tool "$T/a" && cp "$BIN/git-stash-backup" "$T/a/" && reclone "$(bare_path)" "$T/a/git-email-migrate"
      }
      When run layout
      The status should be failure
      The error should include 'give one or more folders'
    End

    It 'on PATH'
      layout() {
        copy_tool "$T/b" && mkdir -p "$T/onpath" && cp "$BIN/git-stash-backup" "$T/onpath/" &&
          reclone "$(bare_path):$T/onpath" "$T/b/git-email-migrate"
      }
      When run layout
      The status should be failure
      The error should include 'give one or more folders'
    End

    It 'or says where it looked'
      layout() { copy_tool "$T/c" && reclone "$(bare_path)" "$T/c/git-email-migrate"; }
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
