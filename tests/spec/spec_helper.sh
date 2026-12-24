# shellcheck shell=sh
# Helpers for the specs. The tools always run as their own processes, so
# ShellSpec's shell and your own shell setup don't affect them.

# The tools under test: this checkout's bin/, or SCRIPTS_BIN (an installed
# copy or the Nix package).
BIN="${SCRIPTS_BIN:-$SHELLSPEC_PROJECT_ROOT/../bin}"

# A fresh temporary folder in $T, with a throwaway git identity, so your
# own git config (signing, hooks, aliases) never applies.
make_temp() {
  T=$(mktemp -d "${TMPDIR:-/tmp}/scripts-spec.XXXXXX")
  export GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1
  git config --global user.name 'Test User'
  git config --global user.email test@example.com
  git config --global init.defaultBranch main
  git config --global advice.detachedHead false
}
remove_temp() { rm -rf "$T"; }

# new_repo PATH [REMOTE-URL...]: a repo with one commit and these origin URLs
new_repo() {
  _dir=$1; shift
  git init -q "$_dir"
  printf 'one\n' > "$_dir/file.txt"
  git -C "$_dir" add file.txt
  git -C "$_dir" commit -q -m 'first commit'
  if [ $# -gt 0 ]; then
    git -C "$_dir" remote add origin "$1"; shift
    for _url in "$@"; do git -C "$_dir" remote set-url --add origin "$_url"; done
  fi
}
