#!/usr/bin/env just --justfile

set shell := ["zsh", "-cu"]
set windows-shell := ["pwsh", "-NoLogo", "-NoProfile", "-Command"]

# On Windows, python3 can be the Microsoft Store's placeholder
python := if os_family() == "windows" { "py -3" } else { "python3" }

[private]
default:
    @just --list

# List this platform's tools and whether they are installed, e.g. `just list --all`.
list *ARGS:
    @{{python}} manage.py list {{ARGS}}

# Copy this platform's tools into $XDG_BIN_HOME (or -d DIR), e.g. `just install -n`.
[group("install")]
install *ARGS:
    {{python}} manage.py install {{ARGS}}

# Remove the copies `just install` made; -f also removes edited ones.
[group("install")]
uninstall *ARGS:
    {{python}} manage.py uninstall {{ARGS}}

# Run the installer's tests, e.g. `just test-manage -v`.
[group("tests")]
test-manage *ARGS:
    {{python}} tests/test_manage.py {{ARGS}}

# Run gem_engine.py's tests, e.g. `just test-engine -v`.
[group("tests")]
test-engine *ARGS:
    {{python}} tests/test_gem_engine.py {{ARGS}}

# Run the PowerShell tools' tests against this checkout, or $SCRIPTS_BIN.
[group("tests")]
test-pwsh:
    pwsh -NoProfile -Command 'Invoke-Pester -Configuration @{ Run = @{ Path = "tests"; Exit = $true } }'

# Run the specs against this checkout, e.g. `SCRIPTS_BIN=~/.local/bin just test`.
[group("tests")]
[unix]
test *ARGS:
    nix develop -c shellspec -c tests {{ARGS}}

# Build the package, run the specs against it, and run the installer's tests.
[group("tests")]
[unix]
check:
    nix flake check
