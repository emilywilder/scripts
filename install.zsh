#!/usr/bin/env zsh
# install.zsh — copy this repo's tools into a bin folder, so they work
# without Nix and don't change while you work in this checkout.
#
#   ./install.zsh [-n] [-d DIR] [NAME...]        install or update
#   ./install.zsh -u [-f] [-n] [-d DIR] [NAME...]  uninstall
#
#   -d DIR  bin folder (default: $XDG_BIN_HOME, else ~/.local/bin). A tool's
#           helper files go to DIR/../lib/<tool>/, where the tool looks for them.
#   -n      dry run: show what would change, change nothing
#   -u      uninstall: remove the copies this would install
#   -f      with -u, also remove copies that differ from this checkout
#   NAME    only these tools (default: every tool in bin/)
#
# Files are copied, never symlinked: bin/ with mode 755, lib/ with mode 644.

emulate -R zsh
setopt err_exit no_unset pipe_fail extended_glob

prog=${0:t}
repo=${0:A:h}

usage() {
  print -u2 "Usage: $prog [-n] [-d DIR] [NAME...]"
  print -u2 "       $prog -u [-f] [-n] [-d DIR] [NAME...]"
  exit 2
}
die()  { print -ru2 -- "$prog: $*"; exit 1 }
warn() { print -ru2 -- "warning: $*" }

local -a o_dry o_uninstall o_force o_dir o_help tools files empty
local t f src dst mode state first i changed=0
zparseopts -D -F -- n=o_dry u=o_uninstall f=o_force d:=o_dir h=o_help 2>/dev/null || usage
(( $#o_help )) && usage
[[ ${1-} == -- ]] && shift
(( $#o_force && ! $#o_uninstall )) && die "-f only goes with -u"

dry=$#o_dry
dir=${${o_dir[-1]-}:-${XDG_BIN_HOME:-$HOME/.local/bin}}
dir=${dir:a}
libdir=${dir:h}/lib

# The tools: executable files in bin/
tools=( $repo/bin/*(N-*:t) )
(( $#tools )) || die "no tools in $repo/bin"
if (( $# )); then
  for t in "$@"; do
    (( ${tools[(Ie)$t]} )) || die "no tool named '$t' (have: $tools)"
  done
  tools=( "$@" )
fi

# Source, destination and mode of every file, in that order
for t in $tools; do
  files+=( $repo/bin/$t $dir/$t 755 )
  for f in $repo/lib/$t/**/*(N.); do
    files+=( $f $libdir/$t/${f#$repo/lib/$t/} 644 )
  done
done

do_it() { (( dry )) || "$@" }
done_msg() { (( dry )) && print "(dry run: nothing changed)"; return 0 }
if (( $#o_uninstall )); then
  for (( i = 1; i <= $#files; i += 3 )); do
    src=$files[i] dst=$files[i+1]
    if [[ -L $dst ]]; then
      print -r -- "skip       ${(D)dst} (a symlink, not a copy from here)"; continue
    elif [[ ! -e $dst ]]; then
      continue
    elif ! cmp -s -- $src $dst && (( ! $#o_force )); then
      print -r -- "skip       ${(D)dst} (differs from this checkout; -f removes it)"; continue
    fi
    print -r -- "remove     ${(D)dst}"
    do_it rm -f -- $dst
    changed=1
  done
  # Empty helper folders, deepest first; never lib/ itself
  for t in $tools; do
    [[ -d $libdir/$t ]] || continue
    for f in $libdir/$t/**/*(N/On) $libdir/$t; do
      empty=( $f(N/^F) )
      (( $#empty )) && do_it rmdir -- $f
    done
  done
  (( changed )) || print "Nothing to remove from ${(D)dir}."
  done_msg
  exit 0
fi

for (( i = 1; i <= $#files; i += 3 )); do
  src=$files[i] dst=$files[i+1] mode=$files[i+2]
  if [[ -L $dst ]]; then
    state="replace    ${(D)dst} (was a symlink)"
  elif [[ ! -e $dst ]]; then
    state="new        ${(D)dst}"
  elif cmp -s -- $src $dst && [[ $(stat -c %a -- $dst 2>/dev/null || stat -f %Lp -- $dst) == $mode ]]; then
    print -r -- "unchanged  ${(D)dst}"; continue
  else
    state="update     ${(D)dst}"
  fi
  print -r -- $state
  do_it mkdir -p -- ${dst:h}
  [[ -L $dst ]] && do_it rm -f -- $dst
  do_it install -m $mode -- $src $dst
done

# Will the shell find these copies?
if (( ! ${path[(Ie)$dir]} )); then
  warn "${(D)dir} is not on your PATH"
else
  rehash
  for t in $tools; do
    first=${commands[$t]-}
    [[ -n $first && ${first:h:a} != $dir ]] || continue
    # Only a copy in a folder earlier on PATH than $dir hides this one
    (( ${path[(Ie)${first:h}]} && ${path[(Ie)${first:h}]} < ${path[(Ie)$dir]} )) &&
      warn "$t: ${(D)first} comes first on PATH, so that copy runs instead"
  done
fi
done_msg
exit 0
