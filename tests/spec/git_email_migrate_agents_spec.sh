# shellcheck shell=sh
# The lines coding agents add to commit messages by default, and what
# agent_lines=fix and agent_trailers turn them into.

Describe "git-email-migrate and agents' lines"
  setup() {
    make_temp
    export GEM_WORK="$T/work" TMPDIR="$T"
    unset GEM_ENGINE GEM_STASH_SCRIPT
    mkdir -p "$GEM_WORK"
    git config --global user.name 'New Name'
    git config --global user.email new@example.net
    agent_repo "$T/src/notes"
  }
  BeforeEach 'setup'
  AfterEach 'remove_temp'

  gem() { "$BIN/git-email-migrate" "$@"; }

  # settings [LINE...]: the old and new address, then these lines
  settings() {
    printf '%s\n' "old_emails=( 'old@example.com' )" "new_email='new@example.net'" "$@" \
      > "$GEM_WORK/config.zsh"
  }
  fix() {
    settings 'agent_lines=fix' \
      "agent_trailers=( 'Claude Opus 5.5==>claude-code:claude-opus-5-5'" \
      "  'Claude Sonnet 5.5==>claude-code:claude-sonnet-5-5' 'Claude Code==>' )"
  }

  # agent_repo DIR: a local-only repo with the default lines, written the way
  # agents write them, beside a person's co-author line and a mention in text
  agent_repo() {
    git init -q "$1" && cd "$1" || return 1
    commit_as_old a 'add a

🤖 Generated with [Claude Code](https://claude.com/claude-code)

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_0123' &&
      commit_as_old b 'add b

Mentions Co-Authored-By: Claude in passing.

Co-authored-by: Ann Other <ann@example.com>
Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>
Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>' &&
      commit_as_old c 'add c

Co-Authored-By: Claude Code <noreply@anthropic.com>' &&
      commit_as_old d 'add d' || return 1
    cd "$T"
  }
  # commit_as_old FILE MESSAGE: a commit with the old address
  commit_as_old() {
    printf '%s\n' "$1" > "$1.txt" && git add "$1.txt" &&
      git -c user.name='Old Name' -c user.email=old@example.com commit -q -m "$2"
  }
  msg() { git -C "$T/src/notes" log -1 --format=%B "main~$1"; }

  Describe 'with agent_lines=fix'
    BeforeEach 'fix'

    It 'turns a co-author line into Assisted-by, and drops the rest of the default'
      run_it() { gem rewrite-local -x "$T/src" >/dev/null 2>&1 && msg 3; }
      When run run_it
      The output should eq 'add a

Assisted-by: claude-code:claude-opus-5-5'
    End

    It "keeps a person's co-author line and a mention in text, with one line per model"
      run_it() { gem rewrite-local -x "$T/src" >/dev/null 2>&1 && msg 2; }
      When run run_it
      The output should eq 'add b

Mentions Co-Authored-By: Claude in passing.

Co-authored-by: Ann Other <ann@example.com>
Assisted-by: claude-code:claude-sonnet-5-5'
    End

    It "drops the line of an agent mapped to nothing"
      run_it() { gem rewrite-local -x "$T/src" >/dev/null 2>&1 && msg 1; }
      When run run_it
      The output should eq 'add c'
    End

    It 'leaves a message without them as it was'
      run_it() { gem rewrite-local -x "$T/src" >/dev/null 2>&1 && msg 0; }
      When run run_it
      The output should eq 'add d'
    End

    It 'counts them, and verify finds nothing afterwards'
      run_it() { gem rewrite-local -x "$T/src" && gem verify "$T/src"; }
      When run run_it
      The status should be success
      The output should include 'mentions: 11 → 0'
      The output should include 'Nothing old found.'
      The error should be defined
    End

    It "are shown by scan with what happens to each"
      When run gem scan "$T/src/notes"
      The status should be success
      The output should include "AGENTS' LINES"
      The output should include 'Co-authored-by: Claude Sonnet 5.5 ×1   → Assisted-by: claude-code:claude-sonnet-5-5'
      The output should include 'Co-authored-by: Claude Code ×1   removed'
      The output should include 'Claude-Session ×1   removed'
      The output should not include 'Ann Other ×'
    End
  End

  Describe 'an agent that agent_trailers leaves out'
    unmapped() {
      settings 'agent_lines=fix' "agent_trailers=( 'Claude Opus 5.5==>claude-code:claude-opus-5-5' )"
    }
    BeforeEach 'unmapped'
    head_before() { git -C "$T/src/notes" rev-parse HEAD; }

    It 'stops rewrite-local before it changes anything, naming the agents'
      run_it() { before=$(head_before) && gem rewrite-local -x "$T/src"; s=$?; [ "$(head_before)" = "$before" ] && return $s; }
      When run run_it
      The status should be failure
      The output should be present
      The error should include "'Claude Sonnet 5.5' ×1"
      The error should include "'Claude Code' ×1"
    End

    It 'is counted by verify, which says what to add'
      When run gem verify "$T/src"
      The status should be failure
      The output should include "with an agent agent_trailers doesn't map"
      The output should include "add to agent_trailers: 'Claude Code' (×1), 'Claude Sonnet 5.5' (×1)"
    End

    It 'is marked in the scan'
      When run gem scan "$T/src/notes"
      The output should include 'Co-authored-by: Claude Code ×1   NOT MAPPED: add it to agent_trailers'
      The error should be defined
    End
  End

  Describe 'with agent_lines=keep, the default'
    It 'leaves them, and still replaces the address'
      run_it() {
        settings && gem rewrite-local -x "$T/src" >/dev/null 2>&1 &&
          git -C "$T/src/notes" log --format='%ae %B' main~1 -1
      }
      When run run_it
      The output should eq 'new@example.net add c

Co-Authored-By: Claude Code <noreply@anthropic.com>'
    End
  End

  Describe 'settings that are refused'
    It "an Assisted-by value that isn't <agent>:<model ID> with a digit"
      run_it() { settings 'agent_lines=fix' "agent_trailers=( 'Claude Code==>claude-code:opus' )" && gem verify "$T/src"; }
      When run run_it
      The status should be failure
      The error should include "agent_trailers: 'claude-code:opus' isn't <agent>:<exact model ID>"
    End

    It 'agent_trailers with agent_lines=keep'
      run_it() { settings "agent_trailers=( 'Claude Code==>' )" && gem verify "$T/src"; }
      When run run_it
      The status should be failure
      The error should include 'set agent_lines=fix'
    End

    It "an entry without ==>"
      run_it() { settings 'agent_lines=fix' "agent_trailers=( 'Claude Code' )" && gem verify "$T/src"; }
      When run run_it
      The status should be failure
      The error should include "agent_trailers: 'Claude Code' is not"
    End
  End

  Describe 'a GitHub-like repo whose pushes a hook checks'
    # A pre-push hook that, like dotfiles' ai-attribution, refuses agents'
    # default lines in the commits being pushed
    hooked_remote() {
      mkdir -p "$T/hooks" "$T/remote" &&
        printf '%s\n' '#!/bin/sh' \
          'while read -r _ sha _ _; do' \
          '  git log --format=%B "$sha" | grep -qiE "^(co-authored-by: claude|claude-session:)" && exit 1' \
          'done' 'exit 0' > "$T/hooks/pre-push" && chmod +x "$T/hooks/pre-push" &&
        git clone -q --bare "$T/src/notes" "$T/remote/notes.git" &&
        git config --global core.hooksPath "$T/hooks"
    }
    url() { printf 'file://%s/remote/notes.git' "$T"; }

    It 'is pushed once the lines are fixed'
      run_it() { hooked_remote && fix && gem rewrite -x "$(url)"; }
      When run run_it
      The status should be success
      The output should include 'pushed; commit map'
      The error should be defined
    End

    It 'is refused by that hook when they are kept'
      run_it() { hooked_remote && settings && gem rewrite -x "$(url)"; }
      When run run_it
      The status should be failure
      The output should be present
      The error should include 'push failed'
    End

    It 'is not rewritten while an agent is unmapped, even in a dry run'
      run_it() {
        hooked_remote &&
          settings 'agent_lines=fix' "agent_trailers=( 'Claude Opus 5.5==>claude-code:claude-opus-5-5' )" &&
          gem rewrite "$(url)"
      }
      When run run_it
      The status should be failure
      The output should not include 'mentions:'
      The error should include "'Claude Code' ×1"
    End
  End
End
