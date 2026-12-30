#!/usr/bin/env just --justfile

set shell := ["zsh", "-cu"]

[private]
default:
    @just --list

# List the tools with their helper files and specs, and each file's language.
list:
    @./list.zsh

# Copy the tools into $XDG_BIN_HOME (or -d DIR), e.g. `just install -n`.
[group("install")]
install *ARGS:
    ./install.zsh {{ARGS}}

# Remove the copies `just install` made; -f also removes edited ones.
[group("install")]
uninstall *ARGS:
    ./install.zsh -u {{ARGS}}

# Run the specs against this checkout, e.g. `SCRIPTS_BIN=~/.local/bin just test`.
[group("tests")]
test *ARGS:
    nix develop -c shellspec -c tests {{ARGS}}

# Build the package and run the specs against it.
[group("tests")]
check:
    nix flake check
