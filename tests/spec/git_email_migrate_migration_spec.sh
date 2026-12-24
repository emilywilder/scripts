# shellcheck shell=sh
# A full rehearsal of git-email-migrate on throwaway repos: every phase in
# order, then a check of each thing the migration must keep or change.
#
# The phases share one set of repos and run in the order written, each one
# building on the last (ShellSpec runs examples in order unless told to
# randomise them). When a phase fails, the phases and checks after it fail
# too: the first failure is the one to look at.

Describe 'git-email-migrate migration'
  # t CMD...: run a fixture command, saying which one failed
  t() { "$@" || { printf 'fixture failed at: %s\n' "$*" >&2; return 1; }; }
  count() { wc -l | tr -d ' '; }

  # Four repos on "machine" $T/m1, three of them clones of two GitHub-like
  # remotes under $T/remote/me, plus worktrees under $T/wt. The expected
  # trees and blobs are recorded in exp_* before anything is migrated.
  build_fixture() {
    make_temp
    export TMPDIR="$T" GEM_WORK="$T/work"
    unset GEM_ENGINE GEM_STASH_SCRIPT
    git config --global user.name 'Old Name'
    git config --global user.email old@example.com
    mkdir -p "$T/remote/me" "$T/m1" "$GEM_WORK"
    url="file://$T/remote/me/proj.git"
    purl="file://$T/remote/me/people.git"

    # A GitHub-like repo with pushed history, an annotated tag, a trailer,
    # an unpushed branch, an unpushed commit on main and two stashes.
    t git init -q --bare "$T/remote/me/proj.git" || return 1
    t git clone -q "$url" "$T/m1/proj" 2>/dev/null || return 1
    cd "$T/m1/proj" || return 1
    printf 'one\n' > a.txt; t git add a.txt && t git commit -qm first || return 1
    printf 'two\n' >> a.txt
    printf 'second\n\nUses old_key_name\nSigned-off-by: Old Name <old@example.com>\n' > "$T/msg"
    t git commit -qa -F "$T/msg" || return 1
    t git tag -a v1 -m 'release v1' || return 1
    printf 'bin\0ary' > b.bin; t git add b.bin && t git commit -qm third || return 1
    t git push -q --tags origin main || return 1
    t git switch -qc feature || return 1
    printf 'feat\n' > f.txt; t git add f.txt && t git commit -qm 'feature work' || return 1
    t git switch -q main || return 1
    printf 'local\n' >> a.txt; t git commit -qam 'unpushed on main' || return 1
    # Worktrees: one on an unpushed branch outside the repo folder, one
    # detached on a commit no branch has, inside the repo folder.
    t git branch side main~1 || return 1
    t git worktree add -q "$T/wt/proj-side" side || return 1
    printf 'side\n' > "$T/wt/proj-side/s.txt"
    t git -C "$T/wt/proj-side" add s.txt && t git -C "$T/wt/proj-side" commit -qm 'side work' || return 1
    printf '.wt/\n' >> .git/info/exclude
    t git worktree add -q --detach "$T/m1/proj/.wt/scratch" main || return 1
    printf 'scratch\n' > .wt/scratch/sc.txt
    t git -C .wt/scratch add sc.txt && t git -C .wt/scratch commit -qm 'detached work' || return 1
    exp_side=$(git -C "$T/wt/proj-side" rev-parse 'HEAD^{tree}')
    exp_scratch=$(git -C .wt/scratch rev-parse 'HEAD^{tree}')
    t git switch -q feature || return 1
    printf 'wip1\n' >> f.txt; t git stash push -q -m 'feature wip' || return 1
    t git switch -q main || return 1
    printf 'wip2\n' >> a.txt; printf 'new\n' > untracked.txt
    t git stash push -q -u -m 'main wip with untracked' || return 1
    printf 'secret=1\n' > .env
    exp_main=$(git rev-parse 'main^{tree}')
    exp_feature=$(git rev-parse 'feature^{tree}')
    exp_s1=$(git rev-parse 'stash@{1}^{tree}')
    exp_s0a=$(git rev-parse 'stash@{0}:a.txt')

    # A second clone of the same repo on the same machine, with its own
    # unpushed commit on main. Its wip branch must not replace proj's.
    t git clone -q "$url" "$T/m1/proj-copy" 2>/dev/null || return 1
    cd "$T/m1/proj-copy" || return 1
    printf 'copy\n' > c.txt; t git add c.txt && t git commit -qm 'copy work on main' || return 1
    exp_copy_main=$(git rev-parse 'main^{tree}')

    # A local-only repo with worktrees and a stash
    t git init -q "$T/m1/notes" || return 1
    cd "$T/m1/notes" || return 1
    printf 'n1\n' > n.txt; t git add n.txt && t git commit -qm 'note 1' || return 1
    printf 'n2\n' >> n.txt; t git commit -qam 'note 2' || return 1
    t git branch extra || return 1
    t git worktree add -q "$T/wt/notes-extra" extra || return 1
    t git worktree add -q --detach "$T/wt/notes-det" HEAD || return 1
    printf 'd\n' > "$T/wt/notes-det/d.txt"
    t git -C "$T/wt/notes-det" add d.txt && t git -C "$T/wt/notes-det" commit -qm 'detached note' || return 1
    exp_notes_det=$(git -C "$T/wt/notes-det" rev-parse 'HEAD^{tree}')
    printf 'n3\n' >> n.txt; t git stash push -q -m 'note wip' || return 1
    exp_notes=$(git rev-parse 'HEAD^{tree}')
    exp_notes_s=$(git rev-parse 'stash@{0}^{tree}')

    # Names and addresses in every kind of place, and a stash next to them
    t git init -q --bare "$T/remote/me/people.git" || return 1
    t git clone -q "$purl" "$T/m1/people" 2>/dev/null || return 1
    cd "$T/m1/people" || return 1
    printf '%s\n' '# notes' 'By OLD NAME <Old@Example.com>, not Old Namesake' 'bold@example.com' > id.txt
    printf '\377\376O\0l\0d\0 \0N\0a\0m\0e\0\n\0' > utf16.txt
    printf 'x\0Old Name\0' > data.bin
    printf 'ssh-ed25519 AAAA old@example.com\n' > old_key_name.pub
    t git add . && t git commit -qm 'people by Old Name' || return 1
    printf 'mail: old@example.com\n' >> id.txt; t git commit -qam 'more' || return 1
    t git push -q origin main || return 1
    printf 'also Old Name\n' >> id.txt; t git stash push -q -m 'stash by Old Name' || return 1
    cd "$T" || return 1

    cat > "$GEM_WORK/config.zsh" <<'EOF'
old_emails=( 'old@example.com' )
new_email='new@example.net'
new_name='New Name'
old_names=( 'Old Name' )
replace_in_files=1
replace_in_paths=1
binary_mentions=keep
extra_replacements=( 'old_key_name==>the old key' )
EOF
  }
  BeforeAll 'build_fixture'
  AfterAll 'remove_temp'

  gem() { "$BIN/git-email-migrate" "$@"; }
  new_identity() {
    git config --global user.name 'New Name'
    git config --global user.email new@example.net
  }

  Describe 'phases'
    It 'scan'
      When run gem scan -o "$T/scan.txt" "$T/m1"
      The status should be success
      The output should be present
      The error should be defined
    End

    It 'inventory'
      When run gem inventory "$T/m1"
      The status should be success
      The output should be present
      The error should be defined
    End

    It 'prepare (dry run)'
      When run gem prepare "$T/m1"
      The status should be success
      The output should include 'DRY RUN'
      The error should be defined
    End

    It 'prepare'
      When run gem prepare -x "$T/m1"
      The status should be success
      The output should be present
      The error should be defined
    End

    It 'rewrite (dry run)'
      When run gem rewrite "$url" "$purl"
      The status should be success
      The output should include 'DRY RUN'
      The error should be defined
    End

    It 'rewrite'
      When run gem rewrite -x "$url" "$purl"
      The status should be success
      The output should be present
      The error should be defined
    End

    It 'reclone (dry run), after the identity changes'
      reclone_dry() { new_identity && gem reclone "$T/m1"; }
      When run reclone_dry
      The status should be success
      The output should include 'DRY RUN'
      The error should be defined
    End

    It 'reclone'
      When run gem reclone -x "$T/m1"
      The status should be success
      The output should be present
      The error should be defined
    End

    It 'rewrite-local'
      When run gem rewrite-local -x "$T/m1"
      The status should be success
      The output should be present
      The error should be defined
    End

    It 'verify'
      When run gem verify "$T/m1"
      The status should be success
      The output should be present
      The error should be defined
    End

    It 'cleanup'
      When run gem cleanup -x "$T/m1"
      The status should be success
      The output should be present
      The error should be defined
    End
  End

  Describe 'GitHub repo'
    g() { git -C "$T/m1/proj" "$@"; }
    all_emails() { g log --all --format='%ae %ce' | sort -u; }
    all_names() { g log --all --format='%an' | sort -u; }
    trailers() { g log --all --format=%B | grep -c 'Signed-off-by: New Name <new@example.net>'; }
    extra_text() { g log --all --format=%B | grep -c 'Uses the old key'; }
    stash_count() { g stash list | count; }
    wip_branches() { g ls-remote origin 'refs/heads/wip/*' | count; }
    remote_emails() { git -C "$T/remote/me/proj.git" log --all --format=%ae | sort -u; }

    It 'keeps the contents of main'
      When call g rev-parse 'main^{tree}'
      The output should eq "$exp_main"
    End

    It 'keeps the contents of feature'
      When call g rev-parse 'feature^{tree}'
      The output should eq "$exp_feature"
    End

    It 'keeps the checked-out branch'
      When call g symbolic-ref --short HEAD
      The output should eq main
    End

    It 'keeps the upstream of main'
      When call g rev-parse --abbrev-ref 'main@{upstream}'
      The output should eq origin/main
    End

    It 'keeps the unpushed commit'
      When call g log -1 --format=%s main
      The output should eq 'unpushed on main'
    End

    It 'rewrites every author and committer address'
      When call all_emails
      The output should eq 'new@example.net new@example.net'
    End

    It 'rewrites every name'
      When call all_names
      The output should eq 'New Name'
    End

    It 'rewrites a trailer'
      When call trailers
      The output should eq 1
    End

    It 'rewrites extra text in a message'
      When call extra_text
      The output should eq 1
    End

    It 'rewrites the tagger'
      When call g for-each-ref refs/tags --format='%(taggeremail)'
      The output should eq '<new@example.net>'
    End

    It 'keeps both stashes'
      When call stash_count
      The output should eq 2
    End

    It 'keeps the older stash contents'
      When call g rev-parse 'stash@{1}^{tree}'
      The output should eq "$exp_s1"
    End

    It 'maps the older stash base to the rewritten feature'
      When call g rev-parse 'stash@{1}^1'
      The output should eq "$(g rev-parse feature)"
    End

    It 'keeps the newer stash contents'
      When call g rev-parse 'stash@{0}:a.txt'
      The output should eq "$exp_s0a"
    End

    It 'keeps the untracked file in the newer stash'
      When call g cat-file -t 'stash@{0}:untracked.txt'
      The output should eq blob
    End

    It 'maps the newer stash base to the rewritten main'
      When call g rev-parse 'stash@{0}^1'
      The output should eq "$(g rev-parse main)"
    End

    It 'removes the wip branches'
      When call wip_branches
      The output should eq 0
    End

    It 'rewrites the remote'
      When call remote_emails
      The output should eq new@example.net
    End
  End

  Describe 'second clone of the GitHub repo'
    c() { git -C "$T/m1/proj-copy" "$@"; }

    It 'keeps its own unpushed commit on main'
      When call c log -1 --format=%s main
      The output should eq 'copy work on main'
    End

    It 'keeps the contents of its main'
      When call c rev-parse 'main^{tree}'
      The output should eq "$exp_copy_main"
    End

    It 'rewrites its unpushed commit'
      When call c log -1 --format=%ae main
      The output should eq new@example.net
    End
  End

  Describe 'GitHub repo worktrees'
    worktree_count() { git -C "$T/m1/proj" worktree list | count; }
    old_side() {
      set -- "$T"/wt/proj-side.pre-email-migrate-*
      [ -d "$1" ] && [ $# -eq 1 ] && git -C "$1" symbolic-ref --short HEAD
    }

    It 'are recreated'
      When call worktree_count
      The output should eq 3
    End

    It 'keep a branch worktree on its branch'
      When call git -C "$T/wt/proj-side" symbolic-ref --short HEAD
      The output should eq side
    End

    It 'keep the branch worktree contents'
      When call git -C "$T/wt/proj-side" rev-parse 'HEAD^{tree}'
      The output should eq "$exp_side"
    End

    It 'keep the detached worktree contents'
      When call git -C "$T/m1/proj/.wt/scratch" rev-parse 'HEAD^{tree}'
      The output should eq "$exp_scratch"
    End

    It 'rewrite the detached worktree commit'
      When call git -C "$T/m1/proj/.wt/scratch" log -1 --format='%s %ae'
      The output should eq 'detached work new@example.net'
    End

    It 'leave the old branch worktree moved aside, still on the old repo'
      When call old_side
      The output should eq side
    End
  End

  Describe 'local-only repo'
    n() { git -C "$T/m1/notes" "$@"; }
    worktree_count() { n worktree list | count; }
    extra_changes() { git -C "$T/wt/notes-extra" status --porcelain --untracked-files=no | count; }
    temp_branches() { n branch --list 'gem-detached-*' | count; }
    all_emails() { n log --all --format=%ae | sort -u; }

    It 'keeps its worktrees'
      When call worktree_count
      The output should eq 3
    End

    It 'keeps the detached worktree contents'
      When call git -C "$T/wt/notes-det" rev-parse 'HEAD^{tree}'
      The output should eq "$exp_notes_det"
    End

    It 'rewrites the detached worktree commit'
      When call git -C "$T/wt/notes-det" log -1 --format=%ae
      The output should eq new@example.net
    End

    It 'leaves the branch worktree clean'
      When call extra_changes
      The output should eq 0
    End

    It 'removes its temporary branches'
      When call temp_branches
      The output should eq 0
    End

    It 'keeps its contents'
      When call n rev-parse 'HEAD^{tree}'
      The output should eq "$exp_notes"
    End

    It 'keeps its stash'
      When call n rev-parse 'stash@{0}^{tree}'
      The output should eq "$exp_notes_s"
    End

    It 'rewrites every address'
      When call all_emails
      The output should eq new@example.net
    End
  End

  Describe 'names and addresses in files'
    p() { git -C "$T/m1/people" "$@"; }
    line() { sed -n "$1p" "$T/m1/people/id.txt"; }
    older_lines() { p show HEAD~1:id.txt | count; }
    utf16() { tr -d '\0' < "$T/m1/people/utf16.txt" | tail -c +3; }
    binary() { tr '\0' ' ' < "$T/m1/people/data.bin"; }
    stashed_line() { p show 'stash@{0}:id.txt' | tail -1; }

    It 'replaces a name and address in a file'
      When call line 2
      The output should eq 'By New Name <new@example.net>, not Old Namesake'
    End

    It "keeps someone else's similar address"
      When call line 3
      The output should eq 'bold@example.com'
    End

    It 'keeps the line count of an older version'
      When call older_lines
      The output should eq 3
    End

    It 'replaces a name in a UTF-16 file'
      When call utf16
      The output should eq 'New Name'
    End

    It 'leaves a binary file alone (binary_mentions=keep)'
      When call binary
      The output should eq 'x Old Name '
    End

    It 'replaces a key comment and renames the file'
      When call cat "$T/m1/people/the old key.pub"
      The output should eq 'ssh-ed25519 AAAA new@example.net'
    End

    It 'replaces a name in a commit message'
      When call p log -1 --format=%s HEAD~1
      The output should eq 'people by New Name'
    End

    It 'replaces a name in a stash message'
      When call p stash list --format=%gs
      The output should eq 'On main: stash by New Name'
    End

    It 'replaces a name in stashed changes'
      When call stashed_line
      The output should eq 'also New Name'
    End
  End

  Describe 'scan report'
    It 'shows the line with the old name and address'
      When call grep -c 'By OLD NAME <Old@Example.com>' "$T/scan.txt"
      The output should not eq 0
    End
  End
End
