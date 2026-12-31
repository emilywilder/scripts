# shellcheck shell=sh
# path_renames: giving single files another path in the whole history.

Describe 'git-email-migrate and path_renames'
  setup() {
    make_temp
    export GEM_WORK="$T/work" TMPDIR="$T"
    unset GEM_ENGINE GEM_STASH_SCRIPT
    mkdir -p "$GEM_WORK"
    git config --global user.email new@example.net
    git init -q "$T/src/notes" && cd "$T/src/notes" || return 1
    # The file, then paths that only look like it, and a mention of it
    add docs/old.txt 'one'
    add docs/Old.txt.bak 'similar'
    add archive/docs/old.txt 'similar'
    add index.txt 'see docs/old.txt'
  }
  BeforeEach 'setup'
  AfterEach 'remove_temp'

  gem() { "$BIN/git-email-migrate" "$@"; }
  n() { git -C "$T/src/notes" "$@"; }
  # add PATH TEXT: commit a file in the current repo
  add() {
    mkdir -p "$(dirname "$1")" && printf '%s\n' "$2" > "$1" &&
      git add -- "$1" && git commit -q -m "add $1"
  }
  # settings [LINE...]: an address no repo has, then these lines
  settings() {
    printf '%s\n' "old_emails=( 'old@example.com' )" "new_email='new@example.net'" "$@" \
      > "$GEM_WORK/config.zsh"
  }
  rename() { settings "path_renames=( 'docs/old.txt==>notes/the new.txt' )"; }
  rewrite() { gem rewrite-local -x "$T/src" >/dev/null; }
  every_path() { n log --all --format= --name-only --no-renames | sort -u; }

  Describe 'renames the file'
    BeforeEach 'rename'

    It 'in the whole history, and no similar path'
      run_it() { rewrite && every_path; }
      When run run_it
      The output should eq 'archive/docs/old.txt
docs/Old.txt.bak
index.txt
notes/the new.txt'
    End

    It 'and leaves mentions of it'
      run_it() { rewrite && n show main:index.txt && n log -1 --format=%s main~3; }
      When run run_it
      The output should eq 'see docs/old.txt
add docs/old.txt'
    End

    It 'and verify finds nothing afterwards'
      run_it() { gem rewrite-local -x "$T/src" && gem verify "$T/src"; }
      When run run_it
      The status should be success
      The output should include '1 path in path_renames'
      The output should include 'mentions: 1 → 0'
      The output should include 'Nothing old found.'
    End

    It 'when it already has the new path in later commits'
      run_it() { mkdir notes && git mv docs/old.txt 'notes/the new.txt' && git commit -qm move && rewrite && every_path; }
      When run run_it
      The output should not include '
docs/old.txt'
      The output should include 'notes/the new.txt'
    End

    It 'in a stash'
      run_it() {
        printf 'two\n' >> docs/old.txt && git stash push -q && rewrite &&
          n show 'stash@{0}:notes/the new.txt'
      }
      When run run_it
      The output should eq 'one
two'
    End

    It 'and is shown by scan, alone'
      run_it() { gem scan "$T/src/notes" | grep '→'; }
      When run run_it
      The output should eq '  docs/old.txt  → notes/the new.txt'
    End
  End

  It 'renames a file with accents in a stash, also when it is empty or binary'
    run_it() {
      add 'josé.txt' one && add 'josé.bin' x || return 1
      settings "path_renames=( 'josé.txt==>jö.txt' 'josé.bin==>b.bin' 'josé.new==>n.new' )"
      printf 'two\n' >> 'josé.txt'; printf 'a\0b' > 'josé.bin'; : > 'josé.new'
      git add . && git stash push -q && rewrite &&
        n show 'stash@{0}:jö.txt' && n show 'stash@{0}:b.bin' | tr '\0' ' ' && n cat-file -s 'stash@{0}:n.new'
    }
    When run run_it
    The output should eq 'one
two
a b0'
  End

  Describe 'refuses to overwrite another file'
    head_of() { n rev-parse HEAD; }
    # refused CMD...: run it, and fail differently if it changed the repo
    refused() {
      before=$(head_of); "$@"; s=$?
      [ "$(head_of)" = "$before" ] && return "$s"
      return 99
    }

    It 'added by another commit, changing nothing'
      run_it() { rename && add 'notes/the new.txt' other && refused gem rewrite-local -x "$T/src"; }
      When run run_it
      The status should eq 1
      The output should be present
      The error should include "'docs/old.txt' → 'notes/the new.txt': commit"
    End

    It 'in a dry run too'
      run_it() { rename && add 'notes/the new.txt' other && gem rewrite-local "$T/src"; }
      When run run_it
      The status should be failure
      The output should be present
      The error should include 'would overwrite other files'
    End

    It 'whose name is a folder in the new path'
      run_it() { rename && add notes other && refused gem rewrite-local -x "$T/src"; }
      When run run_it
      The status should eq 1
      The output should be present
      The error should include "also has 'notes'"
    End

    It 'given the same new path'
      run_it() {
        settings "path_renames=( 'docs/old.txt==>x' 'index.txt==>x' )"
        refused gem rewrite-local -x "$T/src"
      }
      When run run_it
      The status should eq 1
      The output should be present
      The error should include "also has 'index.txt'"
    End

    It 'on a GitHub-like repo, before pushing'
      run_it() {
        rename && add 'notes/the new.txt' other && git clone -q --bare . "$T/remote/notes.git" &&
          refused gem rewrite -x "file://$T/remote/notes.git"
      }
      When run run_it
      The status should eq 1
      The output should not include 'pushed'
      The error should include 'would overwrite other files'
    End

    It 'and scan says so'
      run_it() { rename && add 'notes/the new.txt' other && gem scan "$T/src/notes"; }
      When run run_it
      The output should include "CAN'T BE RENAMED"
    End
  End

  It 'is pushed to a GitHub-like repo'
    run_it() {
      rename && git clone -q --bare . "$T/remote/notes.git" &&
        gem rewrite -x "file://$T/remote/notes.git" >/dev/null 2>&1 &&
        git -C "$T/remote/notes.git" show 'main~3:notes/the new.txt'
    }
    When run run_it
    The output should eq 'one'
  End

  It 'refuses an entry without a new path'
    run_it() { settings "path_renames=( 'docs/old.txt==>' )" && gem verify "$T/src"; }
    When run run_it
    The status should be failure
    The error should include "path_renames: 'docs/old.txt==>' is not"
  End
End
