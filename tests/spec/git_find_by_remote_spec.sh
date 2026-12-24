# shellcheck shell=sh

Describe 'git-find-by-remote'
  setup() {
    make_temp
    R="$T/root"
    mkdir -p "$R/plain-folder"
    new_repo "$R/alpha" git@github.com:me/alpha.git
    new_repo "$R/beta" https://gitlab.com/me/beta.git
    new_repo "$R/gamma"
    new_repo "$R/.hidden" https://example.org/x.git git@github.com:me/hidden.git
  }
  BeforeEach 'setup'
  AfterEach 'remove_temp'

  run_it() { "$BIN/git-find-by-remote" "$@"; }

  It 'lists the repos with a matching remote URL, hidden ones included'
    When run run_it 'github\.com' "$R"
    The status should be success
    The output should eq "$R/alpha
$R/.hidden"
  End

  It 'shows the matching URL with -u'
    When run run_it -u 'github\.com' "$R"
    The output should eq "$R/alpha: git@github.com:me/alpha.git
$R/.hidden: git@github.com:me/hidden.git"
  End

  It 'lists the non-matching repos with -v, those without remotes included'
    When run run_it -v 'github\.com' "$R"
    The output should eq "$R/beta
$R/gamma"
  End

  It 'leaves repos without remotes out with -v -R'
    When run run_it -v -R 'github\.com' "$R"
    The output should eq "$R/beta"
  End

  It 'searches the current folder by default'
    in_root() { cd "$R" && run_it 'gitlab'; }
    When run in_root
    The output should eq "./beta"
  End

  It 'rejects an invalid regular expression'
    When run run_it '(' "$R"
    The status should eq 2
    The error should include 'Invalid regular expression'
  End

  It 'rejects a folder that does not exist'
    When run run_it 'x' "$T/missing"
    The status should eq 2
    The error should include 'Not a directory'
  End

  It 'prints its usage with -h'
    When run run_it -h
    The status should be success
    The output should start with 'Usage: git-find-by-remote'
  End
End
