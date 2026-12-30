# shellcheck shell=sh
# What 'inventory' says about folders that share an origin.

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
End
