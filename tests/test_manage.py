#!/usr/bin/env python3
"""Tests for manage.py, on a made-up repo in a throwaway folder.

They use unittest because ShellSpec doesn't run on Windows. Every platform's
rules are tested on every platform, except file modes and symlinks, which need
a Unix host.
"""

import contextlib
import io
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))

import manage  # noqa: E402

ON_WINDOWS = os.name == "nt"
ORIGINAL_PATH = os.environ.get("PATH", "")

ZSH_TOOL = "#!/usr/bin/env zsh\n# platforms: linux macos\nprint hello\n"
PYTHON_TOOL = (
    "#!/usr/bin/env python3\n# platforms: linux macos windows\n"
    "import sys\nprint('args:', sys.argv[1:])\nsys.exit(3)\n"
)
PWSH_TOOL = "#!/usr/bin/env pwsh\n# platforms: windows\n'hello'\n"


class ManageTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.temp = Path(temporary.name).resolve()
        self.repo = self.temp / "repo"
        self.bin = self.temp / "home" / "bin"
        self.lib = self.temp / "home" / "lib"
        self.write("bin/unix-tool", ZSH_TOOL)
        self.write("bin/any-tool", PYTHON_TOOL)
        self.write("bin/win-tool.ps1", PWSH_TOOL)
        self.write("lib/any-tool/sub/helper.py", "x = 1\n")
        self.write("lib/any-tool/__pycache__/helper.pyc", "junk")
        self.write("tests/spec/any_tool_spec.sh", "")
        self.write("tests/spec/any_tool_more_spec.sh", "")
        # Only the installed folder is on PATH, so there are no warnings
        self.set_path(self.bin)

    def write(self, name, text):
        path = self.repo / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(text.encode())
        return path

    def set_path(self, *folders):
        value = os.pathsep.join(str(folder) for folder in folders)
        patch = mock.patch.dict(os.environ, {"PATH": value, "PATHEXT": ".EXE;.CMD"})
        patch.start()
        self.addCleanup(patch.stop)

    def run_manage(self, *args, platform="linux"):
        """The exit status, stdout and stderr of one command."""
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            try:
                status = manage.main(list(args), repo=self.repo, platform=platform)
            except SystemExit as stop:
                status = stop.code
        return status, out.getvalue(), err.getvalue()

    def manage(self, command, *args, platform="linux"):
        """Run a command on the throwaway bin folder; it must succeed."""
        status, out, err = self.run_manage(
            command, "-d", str(self.bin), *args, platform=platform
        )
        self.assertEqual((status, err), (0, ""))
        return out

    def installed(self):
        home = self.temp / "home"
        return sorted(
            path.relative_to(home).as_posix() for path in home.rglob("*") if path.is_file()
        )


class InstallTest(ManageTest):
    def test_unix_gets_its_own_tools_and_their_helpers(self):
        for platform in ("linux", "macos"):
            with self.subTest(platform):
                self.manage("install", platform=platform)
                self.assertEqual(
                    self.installed(),
                    ["bin/any-tool", "bin/unix-tool", "lib/any-tool/sub/helper.py"],
                )

    def test_windows_gets_its_own_tools_with_launchers(self):
        self.manage("install", platform="windows")
        self.assertEqual(
            self.installed(),
            [
                "bin/any-tool",
                "bin/any-tool.cmd",
                "bin/win-tool.cmd",
                "bin/win-tool.ps1",
                "lib/any-tool/sub/helper.py",
            ],
        )
        self.assertEqual(
            (self.bin / "any-tool.cmd").read_bytes(), b'@py -3 "%~dp0any-tool" %*\r\n'
        )
        self.assertEqual(
            (self.bin / "win-tool.cmd").read_bytes(),
            b'@pwsh -NoProfile -File "%~dp0win-tool.ps1" %*\r\n',
        )

    def test_only_the_named_tools(self):
        self.manage("install", "unix-tool")
        self.assertEqual(self.installed(), ["bin/unix-tool"])

    def test_naming_a_tool_for_another_platform_is_an_error(self):
        status, _, err = self.run_manage(
            "install", "-d", str(self.bin), "any-tool", "unix-tool", platform="windows"
        )
        self.assertEqual(status, 1)
        self.assertIn("unix-tool doesn't run on windows (only: linux macos)", err)
        self.assertFalse(self.bin.exists())

    def test_unknown_tool(self):
        status, _, err = self.run_manage("install", "-d", str(self.bin), "nope")
        self.assertEqual(status, 1)
        self.assertIn("no tool named 'nope'", err)

    def test_no_tools_for_this_platform(self):
        for name in ("any-tool", "win-tool.ps1"):
            (self.repo / "bin" / name).unlink()
        self.assertIn("No tools here run on windows.", self.manage("install", platform="windows"))

    def test_reports_new_unchanged_and_updated_files(self):
        self.assertIn("new        ", self.manage("install", "unix-tool"))
        self.assertIn("unchanged  ", self.manage("install", "unix-tool"))
        (self.bin / "unix-tool").write_text("edited")
        self.assertIn("update     ", self.manage("install", "unix-tool"))
        self.assertEqual((self.bin / "unix-tool").read_bytes(), ZSH_TOOL.encode())

    def test_dry_run_changes_nothing(self):
        out = self.manage("install", "-n")
        self.assertIn("new        ", out)
        self.assertIn("(dry run: nothing changed)", out)
        self.assertFalse((self.temp / "home").exists())

    def test_default_folder(self):
        with mock.patch.dict(os.environ, {"XDG_BIN_HOME": str(self.bin)}):
            self.assertEqual(manage.parse_args(["install"]).dir, self.bin)
        with mock.patch.dict(os.environ, {"XDG_BIN_HOME": ""}):
            self.assertEqual(
                manage.parse_args(["install"]).dir, Path.home() / ".local" / "bin"
            )

    @unittest.skipIf(ON_WINDOWS, "Windows has no file modes")
    def test_sets_and_repairs_modes(self):
        self.manage("install")
        tool, helper = self.bin / "any-tool", self.lib / "any-tool/sub/helper.py"
        self.assertEqual(tool.stat().st_mode & 0o777, 0o755)
        self.assertEqual(helper.stat().st_mode & 0o777, 0o644)
        tool.chmod(0o600)
        self.assertIn("update     ", self.manage("install"))
        self.assertEqual(tool.stat().st_mode & 0o777, 0o755)

    @unittest.skipIf(ON_WINDOWS, "symlinks need extra rights on Windows")
    def test_replaces_a_symlink_and_not_its_target(self):
        target = self.temp / "target"
        target.write_text("keep me")
        self.bin.mkdir(parents=True)
        (self.bin / "unix-tool").symlink_to(target)
        self.assertIn("(was a symlink)", self.manage("install"))
        self.assertFalse((self.bin / "unix-tool").is_symlink())
        self.assertEqual(target.read_text(), "keep me")


class PathWarningTest(ManageTest):
    def test_folder_not_on_path(self):
        self.set_path(self.temp)
        _, _, err = self.run_manage("install", "-d", str(self.bin))
        self.assertIn("is not on your PATH", err)

    def test_another_copy_comes_first(self):
        for platform, name in (("linux", "any-tool"), ("windows", "any-tool.CMD")):
            with self.subTest(platform):
                other = self.temp / platform
                other.mkdir()
                (other / name).write_text("")
                (other / name).chmod(0o755)
                self.set_path(other, self.bin)
                _, _, err = self.run_manage(
                    "install", "-d", str(self.bin), platform=platform
                )
                self.assertIn("any-tool: ", err)
                self.assertIn("comes first on PATH", err)
                self.set_path(self.bin, other)
                self.manage("install", platform=platform)


class UninstallTest(ManageTest):
    def test_removes_everything_install_made(self):
        for platform in manage.PLATFORMS:
            with self.subTest(platform):
                self.manage("install", platform=platform)
                self.manage("uninstall", platform=platform)
                self.assertEqual(self.installed(), [])
                self.assertFalse((self.lib / "any-tool").exists())
                self.assertTrue(self.lib.exists())

    def test_nothing_to_remove(self):
        self.assertIn("Nothing to remove from ", self.manage("uninstall"))

    def test_keeps_edited_copies_unless_forced(self):
        self.manage("install", "unix-tool")
        (self.bin / "unix-tool").write_text("edited")
        self.assertIn("-f removes it", self.manage("uninstall"))
        self.assertEqual(self.installed(), ["bin/unix-tool"])
        self.manage("uninstall", "-f")
        self.assertEqual(self.installed(), [])

    def test_dry_run_changes_nothing(self):
        self.manage("install")
        before = self.installed()
        self.assertIn("remove     ", self.manage("uninstall", "-n"))
        self.assertEqual(self.installed(), before)

    def test_removes_a_tool_that_no_longer_supports_this_platform(self):
        self.manage("install", "any-tool", platform="windows")
        narrowed = PYTHON_TOOL.replace(" windows", "")
        self.write("bin/any-tool", narrowed)
        self.manage("uninstall", "-f", platform="windows")
        self.assertEqual(self.installed(), [])

    @unittest.skipIf(ON_WINDOWS, "symlinks need extra rights on Windows")
    def test_keeps_symlinks(self):
        self.bin.mkdir(parents=True)
        link = self.bin / "unix-tool"
        link.symlink_to(self.repo / "bin" / "unix-tool")
        self.assertIn("(a symlink, not a copy from here)", self.manage("uninstall", "-f"))
        self.assertTrue(link.is_symlink())


class ListTest(ManageTest):
    def test_lists_tools_files_languages_and_platforms(self):
        status, out, _ = self.run_manage("list")
        self.assertEqual(status, 0)
        self.assertEqual(
            [line.split() for line in out.splitlines()],
            [
                ["TOOL", "LANGUAGE", "PLATFORMS"],
                ["any-tool", "python", "linux", "macos", "windows"],
                ["lib/any-tool/sub/helper.py", "python"],
                ["tests/spec/any_tool_more_spec.sh", "shellspec"],
                ["tests/spec/any_tool_spec.sh", "shellspec"],
                ["unix-tool", "zsh", "linux", "macos"],
                ["win-tool", "pwsh", "windows"],
            ],
        )


class DeclarationTest(ManageTest):
    def assert_rejected(self, text, message):
        self.write("bin/bad-tool", text)
        for command in ("list", "install", "uninstall"):
            status, _, err = self.run_manage(command)
            self.assertEqual(status, 1)
            self.assertIn(message, err)

    def test_missing_platforms(self):
        self.assert_rejected("#!/usr/bin/env zsh\n", "no platforms given")

    def test_empty_platforms(self):
        self.assert_rejected("#!/usr/bin/env zsh\n# platforms:\n", "no platforms given")

    def test_unknown_platform(self):
        self.assert_rejected(
            "#!/usr/bin/env zsh\n# platforms: linux beos\n", "unknown platform 'beos'"
        )

    def test_windows_tool_in_a_language_without_a_launcher(self):
        self.assert_rejected(
            "#!/usr/bin/env zsh\n# platforms: windows\n", "can't run zsh tools on Windows"
        )

    def test_two_tools_with_one_name(self):
        self.write("bin/win-tool", PYTHON_TOOL)
        status, _, err = self.run_manage("list")
        self.assertEqual(status, 1)
        self.assertIn("two tools are named 'win-tool'", err)

    def test_this_repo(self):
        self.assertTrue(manage.find_tools(ROOT))


class CommandLineTest(ManageTest):
    def test_help_and_misuse(self):
        status, out, err = self.run_manage("--help")
        self.assertEqual((status, err), (0, ""))
        self.assertIn("usage: manage.py", out)
        for args in ([], ["install", "-f"], ["nonsense"]):
            with self.subTest(args):
                status, out, err = self.run_manage(*args)
                self.assertEqual((status, out), (2, ""))
                self.assertIn("usage: manage.py", err)


@unittest.skipUnless(ON_WINDOWS, "needs Windows")
class LauncherTest(ManageTest):
    def test_launchers_run_the_tools(self):
        path = os.pathsep.join([str(self.bin), ORIGINAL_PATH])
        self.manage("install", platform="windows")
        with mock.patch.dict(os.environ, {"PATH": path}):
            result = subprocess.run(
                [str(self.bin / "any-tool.cmd"), "one two", "three"],
                stdout=subprocess.PIPE,
                universal_newlines=True,
            )
            self.assertEqual(result.stdout.strip(), "args: ['one two', 'three']")
            self.assertEqual(result.returncode, 3)
            result = subprocess.run(
                [str(self.bin / "win-tool.cmd")],
                stdout=subprocess.PIPE,
                universal_newlines=True,
            )
            self.assertEqual(result.stdout.strip(), "hello")


if __name__ == "__main__":
    unittest.main()
