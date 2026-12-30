# shellcheck shell=sh
# What 'inventory' and 'prepare' say about a repo and its origin: folders that
# share one, history that isn't in it, and refs 'reclone' would leave behind.

Describe 'git-email-migrate and origin'
  setup() {
    make_temp
    export GEM_WORK="$T/work" TMPDIR="$T"
    unset GEM_ENGINE GEM_STASH_SCRIPT
    mkdir -p "$GEM_WORK" "$T/src"
    # Without a new identity, inventory would also warn about user.email
    printf '%s\n' "old_emails=( 'test@example.com' )" "new_email='new@example.net'" > "$GEM_WORK/config.zsh"
    git config --global user.email new@example.net
    remote proj
  }
  BeforeEach 'setup'
  AfterEach 'remove_temp'

  # Paths under HOME are shown as ~/…; its real path, as TMPDIR can be a symlink
  gem() { HOME=$(cd "$T" && pwd -P) "$BIN/git-email-migrate" "$@"; }
  url() { printf 'file://%s/remote/me/%s' "$T" "$1"; }
  commit() { git -C "$1" -c user.email=test@example.com commit -q --allow-empty -m "$2"; }

  # remote NAME: a GitHub-like repo with one pushed commit on main
  remote() {
    git init -q --bare "$T/remote/me/$1.git" && git init -q "$T/seed-$1" &&
      commit "$T/seed-$1" "start of $1" &&
      git -C "$T/seed-$1" push -q "$(url "$1.git")" main
  }
  clone() { git clone -q "$(url "$1")" "$T/src/$2"; }
  heads() { git -C "$T/remote/me/$1.git" for-each-ref --format='%(refname) %(objectname)' refs/heads; }

  # restarted_repo: src/old-copy is a clone of a repo that was then started
  # again on main. Its own branch, master, was deleted on origin after the
  # clone, so only its stale origin/master still connects the two.
  restarted_repo() {
    git init -q --bare "$T/remote/me/again.git" && git init -q -b master "$T/before" &&
      commit "$T/before" 'before the restart' &&
      git -C "$T/before" push -q "$(url again.git)" master &&
      git clone -q -b master "$(url again.git)" "$T/src/old-copy" &&
      git init -q "$T/after" && commit "$T/after" 'after the restart' &&
      git -C "$T/after" push -q "$(url again.git)" main :master
  }

  Describe 'folders that share an origin'
    It 'are named in one warning'
      shared() {
        clone proj.git a && clone proj b && remote other && clone other.git c &&
          gem inventory "$T/src" 2>&1 | grep 'is cloned in'
      }
      When run shared
      The status should be success
      The output should eq "  warning: $(url proj.git) is cloned in 2 folders: ~/src/a, ~/src/b"
    End
  End

  Describe 'history that is not in origin'
    It 'is reported by inventory, behind a stale remote-tracking branch'
      inventory() { restarted_repo && gem inventory "$T/src"; }
      When run inventory
      The status should be success
      The output should be present
      The error should include "warning: ~/src/old-copy shares no history with origin ($(url again.git))"
      The error should not include "'reclone'"
    End

    It 'makes prepare -x refuse the repo and carry on with the others'
      prepare() {
        restarted_repo && clone proj.git z && commit "$T/src/z" unpushed || return 1
        before=$(heads again)
        gem prepare -x "$T/src"
        _st=$?
        [ "$(heads again)" = "$before" ] && echo 'again: nothing pushed'
        echo "proj: $(heads proj | grep -c refs/heads/wip/) wip branch"
        return $_st
      }
      When run prepare
      The status should eq 1
      The output should include 'again: nothing pushed'
      The output should include 'proj: 1 wip branch'
      The error should include "1 repo(s) need attention:
  ~/src/old-copy shares no history with origin ($(url again.git))"
    End

    It 'makes the prepare dry run refuse it too'
      dry_run() {
        restarted_repo && git -C "$T/src/old-copy" fetch -q --prune && gem prepare "$T/src"
      }
      When run dry_run
      The status should eq 1
      The output should not include 'push as'
      The error should include "  ~/src/old-copy shares no history with origin ($(url again.git))"
    End

    It 'does not mean a new branch from main'
      new_branch() {
        clone proj.git topic && git -C "$T/src/topic" switch -q -c topic &&
          commit "$T/src/topic" 'new work' && git -C "$T/src/topic" branch -q -D main &&
          gem inventory "$T/src" && gem prepare -x "$T/src"
      }
      When run new_branch
      The status should be success
      The output should include 'branch topic: push as'
      The error should not include 'shares no history'
    End

    It 'is expected after rewrite, and the warning says so'
      rewritten() {
        clone proj.git a && gem prepare -x "$T/src" && gem rewrite -x "$(url proj.git)" &&
          gem inventory "$T/src"
      }
      When run rewritten
      The status should be success
      The output should be present
      The error should include "shares no history with origin ($(url proj.git)); expected if 'rewrite' has run"
    End
  End

  Describe 'a failed fetch'
    unreachable() { clone proj.git a && mv "$T/remote/me/proj.git" "$T/remote/me/gone.git"; }

    It 'is reported by inventory, without a count from the last fetch'
      inventory() { unreachable && gem inventory "$T/src"; }
      When run inventory
      The status should be success
      The line 2 of output should match pattern 'origin *0 *[?] *'
      The error should include "warning: ~/src/a: fetch from origin ($(url proj.git)) failed"
    End

    It 'makes prepare -x list the repo'
      prepare() { unreachable && gem prepare -x "$T/src"; }
      When run prepare
      The status should eq 1
      The output should not include 'back up'
      The error should include 'fetch from origin failed'
      The error should include '1 repo(s) need attention'
    End
  End

  Describe 'refs that reclone would lose:'
    Parameters
      inventory
      prepare
      prepare -x
    End

    # A tag on a commit no branch has, a tag origin has, a tag that is
    # different there, and two editor checkpoints
    lossy_repo() {
      clone proj.git a && cd "$T/src/a" &&
        git tag pushed && git tag moved && git push -q origin pushed moved &&
        git switch -q --detach && commit . 'only in a tag' && git tag -a -m local only-here &&
        git tag -f moved >/dev/null && git update-ref refs/agents/one HEAD &&
        git update-ref refs/agents/two HEAD && git switch -q main && cd "$T"
    }

    It "$* warns about them, and keeps local tags"
      # Even with git set to prune tags along with branches
      warnings() {
        lossy_repo && git config --global fetch.pruneTags true || return 1
        gem "$@" "$T/src" && git -C "$T/src/a" tag
      }
      When run warnings "$@"
      The status should be success
      The output should end with 'moved
only-here
pushed'
      The error should include "warning: ~/src/a: tag only-here isn't on origin; push it or delete it before prepare"
      The error should include 'warning: ~/src/a: tag moved is different on origin'
      The error should include "warning: ~/src/a: 2 refs under refs/agents/ won't survive reclone"
      The error should not include 'tag pushed'
    End
  End
End
