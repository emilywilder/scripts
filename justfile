#!/usr/bin/env just --justfile

set shell := ["zsh", "-cu"]

[private]
default:
    @just --list

# Copy the tools into $XDG_BIN_HOME (or -d DIR), e.g. `just install -n`.
[group("install")]
install *ARGS:
    ./install.zsh {{ARGS}}

# Remove the copies `just install` made; -f also removes edited ones.
[group("install")]
uninstall *ARGS:
    ./install.zsh -u {{ARGS}}
