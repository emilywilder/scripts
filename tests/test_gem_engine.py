#!/usr/bin/env python3
"""Tests for gem_engine.py's handling of agents' lines in commit messages.

The specs in tests/spec/ run git-email-migrate on real repos; these check the
message rules on their own, line by line, without git.
"""

import os
import sys
import tempfile
import unittest
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "lib" / "git-email-migrate"))

import gem_engine  # noqa: E402

OPUS = "claude-code:claude-opus-5-5"


def rules(agent_lines="fix", trailers=None):
    """Rules from a settings file, with each name: value as an agent_trailers entry."""
    lines = ["set\tagent_lines\t" + agent_lines, "email\told@example.com\tnew@example.net"]
    lines += ["agent\t%s\t%s" % item for item in (trailers or {}).items()]
    with tempfile.NamedTemporaryFile("w", suffix=".tsv", delete=False, encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    try:
        return gem_engine.Rules(f.name)
    finally:
        os.unlink(f.name)


def fix(message, r=None):
    return (r or rules(trailers={"Claude Opus 5.5": OPUS})).agents(message.encode())


class AgentLines(unittest.TestCase):
    def test_turns_the_co_author_line_into_assisted_by(self):
        new, left = fix("Add a\n\nCo-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>\n")
        self.assertEqual(new, b"Add a\n\nAssisted-by: " + OPUS.encode() + b"\n")
        self.assertEqual(left, [])

    def test_drops_the_rest_of_the_default_and_the_gap_it_leaves(self):
        new, _ = fix("Add a\n\n\U0001f916 Generated with [Claude Code](https://claude.com/claude-code)\n\n"
                     "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>\n"
                     "Claude-Session: https://claude.ai/code/session_0123\n")
        self.assertEqual(new, b"Add a\n\nAssisted-by: " + OPUS.encode() + b"\n")

    def test_matches_the_line_in_any_capitals(self):
        new, _ = fix("Add a\n\nco-authored-by: claude opus 5.5 <NOREPLY@ANTHROPIC.COM>")
        self.assertEqual(new, b"Add a\n\nAssisted-by: " + OPUS.encode())

    def test_keeps_one_line_for_each_model(self):
        new, _ = fix("Add a\n\nAssisted-by: %s\nCo-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>\n"
                     "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>\n" % OPUS)
        self.assertEqual(new.count(b"Assisted-by"), 1)

    def test_drops_a_line_mapped_to_nothing(self):
        new, left = fix("Add a\n\nCo-Authored-By: Claude Code <noreply@anthropic.com>\n",
                        rules(trailers={"Claude Code": ""}))
        self.assertEqual((new, left), (b"Add a\n", []))

    def test_keeps_people(self):
        for line in ("Co-authored-by: Ann Other <ann@example.com>",
                     "Co-authored-by: Claude Monet <claude@example.com>"):
            with self.subTest(line=line):
                message = "Add a\n\n" + line + "\n"
                self.assertEqual(fix(message), (message.encode(), []))

    def test_treats_a_bare_agent_name_as_an_agent_whatever_the_address(self):
        _, left = fix("Add a\n\nCo-authored-by: Claude <claude@example.com>\n")
        self.assertEqual(left, ["Claude"])

    def test_leaves_a_mention_inside_a_line(self):
        message = "Add a\n\nWithout Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com> lines.\n"
        self.assertEqual(fix(message), (message.encode(), []))

    def test_lists_an_unmapped_agent_once_a_message_and_leaves_its_line(self):
        message = ("Add a\n\nCo-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>\n"
                   "Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>\n")
        self.assertEqual(fix(message), (message.encode(), ["Claude Sonnet 5.5"]))

    def test_changes_nothing_with_agent_lines_keep(self):
        message = "Add a\n\nCo-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>\n"
        self.assertEqual(fix(message, rules("keep")), (message.encode(), []))

    def test_is_part_of_the_message_rules(self):
        r = rules(trailers={"Claude Opus 5.5": OPUS})
        new = r.message(b"Add a\n\nCo-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>\n"
                        b"Reported-by: Old <old@example.com>\n")
        self.assertEqual(new, b"Add a\n\nAssisted-by: " + OPUS.encode() + b"\nReported-by: Old <new@example.net>\n")


class Settings(unittest.TestCase):
    def test_accepts_agent_and_model(self):
        self.assertIsNone(rules(trailers={"Claude Opus 5.5": OPUS, "Claude Code": ""}).check())

    def test_refuses_a_model_without_a_version(self):
        self.assertIn("isn't <agent>:<exact model ID>", rules(trailers={"Claude Code": "claude-code:opus"}).check())

    def test_refuses_a_value_without_the_agent(self):
        self.assertIn("isn't <agent>:<exact model ID>", rules(trailers={"Claude Code": "claude-opus-5-5"}).check())

    def test_refuses_trailers_while_agent_lines_is_keep(self):
        self.assertIn("set agent_lines=fix", rules("keep", {"Claude Code": ""}).check())

    def test_refuses_another_agent_lines_value(self):
        self.assertIn("agent_lines must be keep or fix", rules("yes").check())


if __name__ == "__main__":
    unittest.main()
