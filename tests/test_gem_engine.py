#!/usr/bin/env python3
"""Tests for gem_engine.py's agents' lines and path_renames.

The specs in tests/spec/ run git-email-migrate on real repos; these check the
rules on their own, without git.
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


class PathRenames(unittest.TestCase):
    @staticmethod
    def rules(*renames, **opts):
        lines = ["set\t%s\t%s" % o for o in opts.items()] + ["name\tOld Name\tNew Name"]
        lines += ["path\t%s\t%s" % r for r in renames]
        with tempfile.NamedTemporaryFile("w", suffix=".tsv", delete=False, encoding="utf-8") as f:
            f.write("\n".join(lines) + "\n")
        try:
            return gem_engine.Rules(f.name)
        finally:
            os.unlink(f.name)

    def test_matches_only_the_whole_path_in_the_same_capitals(self):
        r = self.rules(("a/old.txt", "b/new.txt"))
        self.assertEqual(r.path(b"a/old.txt"), b"b/new.txt")
        for p in (b"a/Old.txt", b"a/old.txt.bak", b"x/a/old.txt", b"a/old.txt/x", b"Old Name"):
            with self.subTest(path=p):
                self.assertEqual(r.path(p), p)

    def test_wins_over_replace_in_paths(self):
        r = self.rules(("Old Name/a", "kept/a"), replace_in_paths="1")
        self.assertEqual((r.path(b"Old Name/a"), r.path(b"Old Name/b")), (b"kept/a", b"New Name/b"))

    def test_refuses_paths_that_cannot_work(self):
        for old, new in (("/a", "b"), ("a", "b/"), ("a", "../b"), ("a", ".git/b"), ("./a", "b"),
                         ("a", "b\\c"), ("a", 'b"c'), ("a", "a")):
            with self.subTest(old=old, new=new):
                self.assertIn("path_renames", self.rules((old, new)).check() or "")

    def test_refuses_entries_that_conflict(self):
        for pairs in ((("a", "b"), ("b", "c")), (("a", "b"), ("a", "c")), (("a", "x"), ("b", "x/y"))):
            with self.subTest(pairs=pairs):
                self.assertIn("path_renames", self.rules(*pairs).check() or "")
        self.assertIsNone(self.rules(("a", "x"), ("b", "y/z")).check())

    def test_refuses_a_new_path_replace_in_paths_would_change(self):
        self.assertIsNone(self.rules(("a", "Old Name")).check())
        self.assertIn("replace_in_paths", self.rules(("a", "Old Name"), replace_in_paths="1").check())

    def test_changes_patch_headers_and_nothing_else(self):
        r = self.rules(("a b.txt", "c.txt"), ("jos\u00e9", "n \u00f6"))
        for old, new in (
                (b"diff --git a/a b.txt b/a b.txt", b"diff --git a/c.txt b/c.txt"),
                (b"--- a/a b.txt\t", b"--- a/c.txt\t"),
                (b"rename from a b.txt", b"rename from c.txt"),
                (b'diff --git "a/jos\\303\\251" "b/jos\\303\\251"', b'diff --git "a/n \\303\\266" "b/n \\303\\266"'),
                (b'+++ "b/jos\\303\\251"', b'+++ "b/n \\303\\266"')):
            with self.subTest(old=old):
                self.assertEqual(gem_engine.patch_text(r, old), new)
        for same in (b"--- /dev/null", b"diff --git a/x/a b.txt b/x/a b.txt",
                     b"--- a/f\n+++ b/f\n@@ -1 +1 @@\n--- a/a b.txt\n+++ b/a b.txt"):
            with self.subTest(same=same):
                self.assertEqual(gem_engine.patch_text(r, same), same)


if __name__ == "__main__":
    unittest.main()
