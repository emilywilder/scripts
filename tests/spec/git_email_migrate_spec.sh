# shellcheck shell=sh

Describe 'git-email-migrate'
  # The engine beside the real script, as the script finds it. SCRIPTS_BIN can be
  # a profile's bin/ whose tools are links into the Nix store, with no ../lib.
  ENGINE="$(dirname "$(realpath "$BIN/git-email-migrate")")/../lib/git-email-migrate/gem_engine.py"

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

  # real_temp: $T without symlinks, as the script reports its own location.
  # On macOS, TMPDIR is under /var, a symlink to /private/var.
  real_temp() { (cd "$T" && pwd -P); }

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
      The error should include "gem_engine.py not found; looked in: $(real_temp)/d/lib/git-email-migrate/gem_engine.py, $(real_temp)/d/bin/gem_engine.py"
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
      The error should include "stash script not found at $(real_temp)/c/git-stash-backup"
    End
  End

  Describe 'on a repo owned by another user'
    # Git's own test switch: every repo looks like someone else's
    foreign() { GIT_TEST_ASSUME_DIFFERENT_OWNER=1 "$@"; }
    gem() { foreign "$BIN/git-email-migrate" "$@"; }
    settings() {
      mkdir -p "$GEM_WORK"
      printf '%s\n' "old_emails=( 'test@example.com' )" "new_email='new@example.net'" > "$GEM_WORK/config.zsh"
    }

    It 'is refused by plain git, so these specs test something'
      When run foreign git -C "$T/repo" rev-parse --git-dir
      The status should be failure
      The error should include 'dubious ownership'
    End

    It 'scans the repo'
      When run gem scan "$T/repo"
      The status should be success
      The output should include '● test@example.com'
      The error should not include 'error:'
    End

    It 'scans a bare repo'
      bare() { git clone -q --bare "$T/repo" "$T/bare.git" && gem scan "$T/bare.git"; }
      When run bare
      The status should be success
      The output should include '● test@example.com'
      The error should not include 'error:'
    End

    It 'counts what is left in it'
      count() {
        printf 'email\ttest@example.com\tnew@example.net\n' > "$T/rules.tsv"
        PYTHONDONTWRITEBYTECODE=1 foreign python3 "$ENGINE" count "$T/rules.tsv" "$T/repo"
      }
      When run count
      The status should be success
      The line 1 of output should eq 2
    End

    It 'inventories it with its real type'
      inventory() {
        settings && git -C "$T/repo" remote add origin https://host.example/me/repo.git &&
          gem inventory "$T/repo"
      }
      When run inventory
      The status should be success
      The line 2 of output should start with 'origin'
      The error should be defined
    End

    It 'verifies it'
      verify() { settings && gem verify "$T/repo"; }
      When run verify
      The status should be failure
      The output should include 'FOUND     2'
      The error should not include 'error:'
    End

    It 'still refuses to rewrite it'
      rewrite_local() {
        settings && git config --global user.email new@example.net && gem rewrite-local -x "$T/repo"
      }
      When run rewrite_local
      The status should be failure
      The output should not include 'back up'
      The error should include 'could not search'
    End

    Describe 'reports it instead of skipping it:'
      Parameters
        prepare
        reclone
        cleanup
      End

      It "$1"
        phase() { settings && git config --global user.email new@example.net && gem "$1" "$T/repo"; }
        When run phase "$1"
        The status should be failure
        The output should include 'DRY RUN'
        The error should include "git can't read"
        The error should include 'safe.directory'
        The error should include '1 repo(s) need attention'
      End
    End

    It 'prepares it once safe.directory names it'
      trusted() {
        settings && git -C "$T/repo" remote add origin https://host.example/me/repo.git &&
          git config --global --add safe.directory "$(cd "$T/repo" && pwd -P)" && gem prepare "$T/repo"
      }
      When run trusted
      The status should be success
      The output should include 'branch main: push as'
      The error should be defined
    End
  End

  Describe 'scan -l'
    # Two authors, a tag, a stash, and an address in a message and in a file
    people_repo() {
      git init -q "$T/people" && cd "$T/people" || return 1
      printf 'one\n' > a.txt && git add a.txt &&
        git commit -q -m first -m 'Reported-by: Rae <rae@example.com>' &&
        printf 'write to sam@example.com\n' > b.txt && git add b.txt &&
        git commit -q --author='Ann Other <Ann@Example.com>' -m second &&
        git tag -a v1 -m 'release v1' &&
        printf 'two\n' >> a.txt && git stash push -q || return 1
      cd "$T"
    }
    # Paths under HOME are shown as ~/…; its real path, as TMPDIR can be a symlink
    scan_l() { HOME=$(cd "$T" && pwd -P) "$BIN/git-email-migrate" scan -l "$@"; }
    list() { people_repo && scan_l "$@"; }
    # row LABEL COUNT WHERE NAME ADDRESS
    row() { printf '%s\t%s\t%s\t%s\t%s\n' "$2" "$3" "$4" "$5" "$1"; }
    # The stash is two commits: the changes and the index
    people_rows() {
      row "$1" 3 author 'Test User' test@example.com
      row "$1" 1 author 'Ann Other' ann@example.com
      row "$1" 4 committer 'Test User' test@example.com
      row "$1" 1 tagger 'Test User' test@example.com
      row "$1" 1 message '' rae@example.com
      row "$1" 1 file '' sam@example.com
    }

    It 'prints a line per identity and nothing else'
      When run list "$T/people"
      The status should be success
      The output should eq "$(people_rows '~/people')"
      The error should be defined
    End

    It 'lists every repo in a folder'
      both() { list "$T" | cut -f 5 | uniq; }
      When run both
      The status should be success
      The output should eq '~/people
~/repo'
      The error should be defined
    End

    It 'labels a URL with the URL'
      When run list "file://$T/repo"
      The status should be success
      The output should eq "$(row "file://$T/repo" 1 author 'Test User' test@example.com
        row "file://$T/repo" 1 committer 'Test User' test@example.com)"
      The error should be defined
    End

    It 'writes only the list to the -o file'
      to_file() { list -o "$T/list.tsv" "$T/people" >/dev/null && cat "$T/list.tsv"; }
      When run to_file
      The status should be success
      The output should eq "$(people_rows '~/people')"
      The error should be defined
    End

    It 'turns a tab in a name into a space'
      tabbed() {
        GIT_AUTHOR_NAME="$(printf 'Tab\tName')" GIT_AUTHOR_EMAIL=tab@example.com \
          git -C "$T/repo" commit -q --allow-empty -m tab &&
          scan_l "$T/repo"
      }
      When run tabbed
      The status should be success
      The output should include "$(row '~/repo' 1 author 'Tab Name' tab@example.com)"
      The error should be defined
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
