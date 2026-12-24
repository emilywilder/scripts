# shellcheck shell=sh

Describe 'git-stash-backup'
  # A repo with two stashes: "first" changes file.txt, "second" also holds
  # an untracked file.
  setup() {
    make_temp
    REPO="$T/repo"
    new_repo "$REPO"
    cd "$REPO" || return 1
    printf 'two\n' >> file.txt
    git stash push -q -m first
    printf 'three\n' >> file.txt
    printf 'new\n' > untracked.txt
    git stash push -q -u -m second
    git stash list --format=%gs > "$T/list.before"
    git stash show -p 'stash@{0}' > "$T/stash0.before"
    git stash show -p 'stash@{1}' > "$T/stash1.before"
  }
  BeforeEach 'setup'
  AfterEach 'remove_temp'

  tool() { "$BIN/git-stash-backup" "$@"; }
  stash_list() { git -C "$REPO" stash list --format=%gs; }

  Describe 'backup'
    It 'writes one numbered patch per stash'
      When run tool backup -u -o "$T/bk"
      The status should be success
      The output should include 'Backed up 2 stash(es)'
      The path "$T/bk/000-$(date +%Y%m%d)-on-main-second.patch" should be file
      The path "$T/bk/001-$(date +%Y%m%d)-on-main-first.patch" should be file
    End

    It 'says so when there is nothing to back up'
      no_stashes() { git stash clear && tool backup -o "$T/bk"; }
      When run no_stashes
      The output should eq 'No stashes to back up.'
      The path "$T/bk" should not be exist
    End

    It 'compresses the backup with -z'
      When run tool backup -z -o "$T/bk"
      The status should be success
      The output should include 'Compressed to'
      The path "$T/bk" should not be exist
      Assert test -n "$(find "$T" -maxdepth 1 -name '*-repo-bk.tar.xz')"
    End
  End

  Describe 'restore'
    round_trip() {
      tool backup -u -o "$T/bk" >/dev/null && git stash clear && tool restore "$1"
    }

    It 'recreates the stashes in the same order, with the same changes'
      When run round_trip "$T/bk"
      The status should be success
      The output should include 'Restored 2 stash(es)'
      The result of function stash_list should eq "$(cat "$T/list.before")"
      Assert test "$(git stash show -p 'stash@{1}')" = "$(cat "$T/stash1.before")"
    End

    It 'brings back untracked files saved with -u'
      restore_and_apply() {
        round_trip "$T/bk" >/dev/null && git checkout -q -- . && git stash apply -q 'stash@{0}' &&
          cat untracked.txt
      }
      When run restore_and_apply
      The output should eq 'new'
    End

    It 'restores from a -z archive'
      from_archive() {
        tool backup -z -o "$T/bk" >/dev/null && git stash clear &&
          tool restore "$(find "$T" -maxdepth 1 -name '*.tar.xz')"
      }
      When run from_archive
      The output should include 'Restored 2 stash(es)'
      The result of function stash_list should eq "$(cat "$T/list.before")"
    End

    It 'changes nothing with -n'
      dry() { tool backup -o "$T/bk" >/dev/null && git stash clear && tool restore -n "$T/bk"; }
      When run dry
      The output should include 'Dry run: 2 stash(es) would be restored'
      The result of function stash_list should eq ''
    End

    It 'fails on a folder with no patches'
      When run tool restore "$T"
      The status should be failure
      The error should include 'no stash patches found'
    End
  End
End

Describe 'git-stash-backup usage'
  It 'prints help on stdout and succeeds with -h'
    When run "$BIN/git-stash-backup" -h
    The status should be success
    The output should start with 'Usage: git-stash-backup'
  End

  It 'prints usage on stderr and exits 2 with no command'
    When run "$BIN/git-stash-backup"
    The status should eq 2
    The error should start with 'Usage: git-stash-backup'
  End
End
