#!/usr/bin/env zsh
# list.zsh — list this repo's tools with their helper files and specs, and the
# language each file is written in.

emulate -R zsh
setopt err_exit no_unset extended_glob

cd -- ${0:A:h}

# Language: from the shebang if there is one, else from the extension
lang() {
  local line= word
  [[ $1 == *_spec.sh ]] && { print shellspec; return }
  IFS= read -r line < $1 || true
  if [[ $line == '#!'* ]]; then
    for word in ${=line#\#!}; do
      [[ ${word:t} == env || $word == -* || $word == *=* ]] && continue
      print -r -- ${${word:t}%%[0-9.]##}; return
    done
  fi
  case ${1:e} in
    py) print python ;;
    '') print unknown ;;
    *) print -r -- ${1:e} ;;
  esac
}

typeset -a rows
for tool in bin/*(N-*); do
  name=${tool:t}
  rows+=( $name "$(lang $tool)" )
  for f in lib/$name/**/*(N.) tests/spec/${name//-/_}(|_*)_spec.sh(N.); do
    rows+=( "  $f" "$(lang $f)" )
  done
done

width=0
for f l in $rows; do if (( $#f > width )); then width=$#f; fi; done
for f l in $rows; do print -r -- "${(r:width:)f}  $l"; done
