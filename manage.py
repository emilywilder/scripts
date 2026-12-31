#!/usr/bin/env python3
"""Install, uninstall and list this repo's tools, on macOS, Linux and Windows.

Tools are copied, never symlinked, so they don't change while you work in this
checkout. Each file in bin/ names the platforms it runs on in a comment near
the top:

    # platforms: linux macos windows

On Windows, each tool also gets a <tool>.cmd launcher, since Windows doesn't
read shebangs.
"""

import argparse
import contextlib
import os
import re
import sys
import tempfile
from pathlib import Path

REPO = Path(__file__).resolve().parent
PLATFORMS = ("linux", "macos", "windows")
# The platforms comment must be within this many lines of the top
HEADER_LINES = 20
# Whether this host has file modes to set and compare, whatever the platform
# being installed for
HAS_MODES = os.name != "nt"
# How a Windows launcher runs a tool, by the tool's language
WINDOWS_COMMANDS = {"python": "py -3", "pwsh": "pwsh -NoProfile -File"}


class Error(Exception):
    """A problem to report to the user, without a traceback."""


def current_platform():
    return {"darwin": "macos", "win32": "windows"}.get(sys.platform, sys.platform)


def language(path):
    """The language of a file: from its shebang, else from its extension."""
    if path.name.endswith("_spec.sh"):
        return "shellspec"
    with open(path, encoding="utf-8", errors="replace") as file:
        line = file.readline()
    if line.startswith("#!"):
        for word in line[2:].split():
            name = word.rsplit("/", 1)[-1]
            if name == "env" or word.startswith("-") or "=" in word:
                continue
            return re.sub(r"[0-9.]+$", "", name)
    extension = path.suffix[1:]
    return {"py": "python", "ps1": "pwsh", "": "unknown"}.get(extension, extension)


def read_platforms(path):
    """The platforms a tool says it runs on."""
    with open(path, encoding="utf-8", errors="replace") as file:
        header = [line for _, line in zip(range(HEADER_LINES), file)]
    for line in header:
        match = re.match(r"#\s*platforms:(.*)", line)
        if match:
            names = match.group(1).split()
            unknown = [name for name in names if name not in PLATFORMS]
            if unknown:
                raise Error(
                    f"{path}: unknown platform '{unknown[0]}' (use: {' '.join(PLATFORMS)})"
                )
            if names:
                return names
            break
    raise Error(
        f"{path}: no platforms given; add a line such as '# platforms: linux macos'"
        f" to its first {HEADER_LINES} lines"
    )


class Tool:
    def __init__(self, repo, path):
        self.path = path
        # PowerShell needs the .ps1 extension; it isn't part of the command
        self.name = path.stem if path.suffix == ".ps1" else path.name
        self.language = language(path)
        self.platforms = read_platforms(path)
        self.lib = repo / "lib" / self.name
        self.helpers = sorted(
            file
            for file in self.lib.rglob("*")
            if file.is_file()
            and not file.is_symlink()
            and not any(
                part.startswith(".") or part == "__pycache__"
                for part in file.relative_to(self.lib).parts
            )
        )
        spec = self.name.replace("-", "_")
        specs = repo / "tests" / "spec"
        self.specs = sorted(
            [*specs.glob(f"{spec}_spec.sh"), *specs.glob(f"{spec}_*_spec.sh")]
        )

    def launcher(self):
        """The contents of the Windows launcher, or None if there can't be one."""
        command = WINDOWS_COMMANDS.get(self.language)
        if command is None:
            return None
        return f'@{command} "%~dp0{self.path.name}" %*\r\n'.encode()

    def files(self, bindir, platform):
        """(contents, destination, mode) of each file an install makes."""
        libdir = bindir.parent / "lib" / self.name
        files = [(self.path.read_bytes(), bindir / self.path.name, 0o755)]
        if platform == "windows" and self.launcher():
            files.append((self.launcher(), bindir / f"{self.name}.cmd", 0o755))
        for helper in self.helpers:
            destination = libdir / helper.relative_to(self.lib)
            files.append((helper.read_bytes(), destination, 0o644))
        return files


def find_tools(repo):
    """Every tool in bin/, by name."""
    tools = {}
    for path in sorted((repo / "bin").glob("*")):
        if path.name.startswith(".") or not path.is_file():
            continue
        tool = Tool(repo, path)
        if tool.name in tools:
            raise Error(f"two tools are named '{tool.name}' in {repo / 'bin'}")
        if "windows" in tool.platforms and tool.launcher() is None:
            raise Error(f"{path}: can't run {tool.language} tools on Windows")
        tools[tool.name] = tool
    if not tools:
        raise Error(f"no tools in {repo / 'bin'}")
    return tools


def pick_tools(tools, names):
    for name in names:
        if name not in tools:
            raise Error(f"no tool named '{name}' (have: {' '.join(tools)})")
    return [tools[name] for name in names] if names else list(tools.values())


def default_bindir():
    return os.environ.get("XDG_BIN_HOME") or os.path.join("~", ".local", "bin")


def shown(path):
    """A path as text, with the home folder as ~."""
    try:
        return os.path.join("~", path.relative_to(Path.home()))
    except (ValueError, RuntimeError):
        return str(path)


def write_file(contents, destination, mode):
    """Replace the destination in one step, even if it is a symlink."""
    destination.parent.mkdir(parents=True, exist_ok=True)
    handle, temporary = tempfile.mkstemp(dir=destination.parent)
    try:
        with os.fdopen(handle, "wb") as file:
            file.write(contents)
        if HAS_MODES:
            os.chmod(temporary, mode)
        os.replace(temporary, destination)
    except BaseException:
        with contextlib.suppress(FileNotFoundError):
            os.unlink(temporary)
        raise


def is_current(contents, destination, mode):
    if destination.read_bytes() != contents:
        return False
    return not HAS_MODES or destination.stat().st_mode & 0o777 == mode


def same_folder(one, other):
    return os.path.normcase(os.path.abspath(one)) == os.path.normcase(other)


def find_command(folder, name, platform):
    """The file that running `name` would start from this folder, if any."""
    if platform == "windows":
        extensions = [".ps1", *os.environ.get("PATHEXT", ".EXE;.CMD").split(";")]
        candidates = [Path(folder, name + extension) for extension in extensions]
    else:
        candidates = [Path(folder, name)]
    for candidate in candidates:
        if candidate.is_file() and os.access(candidate, os.X_OK):
            return candidate
    return None


def check_path(tools, bindir, platform):
    """Warn if the shell won't find the installed copies."""
    folders = [folder for folder in os.environ.get("PATH", "").split(os.pathsep) if folder]
    position = next(
        (i for i, folder in enumerate(folders) if same_folder(folder, bindir)), None
    )
    if position is None:
        warn(f"{shown(bindir)} is not on your PATH")
        return
    for tool in tools:
        command = tool.name if platform == "windows" else tool.path.name
        for folder in folders[:position]:
            found = find_command(folder, command, platform)
            if found:
                warn(
                    f"{tool.name}: {shown(found)} comes first on PATH,"
                    " so that copy runs instead"
                )
                break


def warn(message):
    print(f"warning: {message}", file=sys.stderr)


def install(tools, args, platform):
    chosen = pick_tools(tools, args.names)
    for tool in chosen:
        if args.names and platform not in tool.platforms:
            raise Error(
                f"{tool.name} doesn't run on {platform} (only: {' '.join(tool.platforms)})"
            )
    chosen = [tool for tool in chosen if platform in tool.platforms]
    if not chosen:
        print(f"No tools here run on {platform}.")
        return
    for tool in chosen:
        for contents, destination, mode in tool.files(args.dir, platform):
            if destination.is_symlink():
                print(f"replace    {shown(destination)} (was a symlink)")
            elif not destination.exists():
                print(f"new        {shown(destination)}")
            elif is_current(contents, destination, mode):
                print(f"unchanged  {shown(destination)}")
                continue
            else:
                print(f"update     {shown(destination)}")
            if not args.dry_run:
                write_file(contents, destination, mode)
    check_path(chosen, args.dir, platform)
    if args.dry_run:
        print("(dry run: nothing changed)")


def uninstall(tools, args, platform):
    # Every tool, not only this platform's: its platforms may have changed
    # since it was installed
    chosen = pick_tools(tools, args.names)
    changed = False
    for tool in chosen:
        for contents, destination, _ in tool.files(args.dir, platform):
            if destination.is_symlink():
                print(f"skip       {shown(destination)} (a symlink, not a copy from here)")
                continue
            if not destination.exists():
                continue
            if not args.force and destination.read_bytes() != contents:
                print(
                    f"skip       {shown(destination)}"
                    " (differs from this checkout; -f removes it)"
                )
                continue
            print(f"remove     {shown(destination)}")
            if not args.dry_run:
                destination.unlink()
            changed = True
        # Empty helper folders, deepest first; never lib/ itself
        libdir = args.dir.parent / "lib" / tool.name
        if not args.dry_run and not libdir.is_symlink():
            for folder, _, _ in os.walk(libdir, topdown=False):
                if not os.listdir(folder):
                    os.rmdir(folder)
    if not changed:
        print(f"Nothing to remove from {shown(args.dir)}.")
    if args.dry_run:
        print("(dry run: nothing changed)")


def list_tools(tools, repo):
    rows = [("TOOL", "LANGUAGE", "PLATFORMS")]
    for tool in tools.values():
        rows.append((tool.name, tool.language, " ".join(tool.platforms)))
        for file in [*tool.helpers, *tool.specs]:
            rows.append((f"  {file.relative_to(repo).as_posix()}", language(file), ""))
    widths = [max(len(row[column]) for row in rows) for column in (0, 1)]
    for name, lang, platforms in rows:
        print(f"{name:{widths[0]}}  {lang:{widths[1]}}  {platforms}".rstrip())


def parse_args(argv):
    parser = argparse.ArgumentParser(
        prog="manage.py", description="Install, uninstall and list this repo's tools."
    )
    commands = parser.add_subparsers(dest="command", metavar="COMMAND", required=True)

    shared = argparse.ArgumentParser(add_help=False)
    shared.add_argument(
        "-n", "--dry-run", action="store_true", help="show what would change, change nothing"
    )
    shared.add_argument(
        "-d",
        "--dir",
        default=default_bindir(),
        help="bin folder (default: $XDG_BIN_HOME, else ~/.local/bin); a tool's"
        " helper files go to DIR/../lib/<tool>/",
    )
    shared.add_argument("names", nargs="*", metavar="NAME", help="only these tools")

    commands.add_parser("install", parents=[shared], help="install or update the tools")
    remove = commands.add_parser(
        "uninstall", parents=[shared], help="remove the copies that install made"
    )
    remove.add_argument(
        "-f",
        "--force",
        action="store_true",
        help="also remove copies that differ from this checkout",
    )
    commands.add_parser(
        "list", help="list the tools with their files, languages and platforms"
    )

    args = parser.parse_args(argv)
    if args.command != "list":
        args.dir = Path(os.path.abspath(os.path.expanduser(args.dir)))
    return args


def main(argv=None, repo=REPO, platform=None):
    platform = platform or current_platform()
    args = parse_args(argv)
    try:
        tools = find_tools(repo)
        if args.command == "install":
            install(tools, args, platform)
        elif args.command == "uninstall":
            uninstall(tools, args, platform)
        else:
            list_tools(tools, repo)
    except (Error, OSError) as error:
        print(f"manage.py: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    # A Windows pipe may use an encoding that lacks a character in a path
    sys.stdout.reconfigure(errors="replace")
    sys.exit(main())
