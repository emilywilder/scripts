#!/usr/bin/env python3
"""gem_engine.py - finds and replaces names and email addresses in git history.

Used by git-email-migrate, which finds it in ../lib/git-email-migrate/ or
next to itself.

    gem_engine.py check   RULES                 validate the settings
    gem_engine.py count   RULES REPO            mentions left, for the zsh script
    gem_engine.py agents  RULES REPO            agents' lines agent_trailers doesn't map
    gem_engine.py clashes RULES REPO            path_renames that would overwrite a file
    gem_engine.py patches RULES SRC DST         apply the rules to stash patches
    gem_engine.py scan    RULES [options] REPO  readable report of what is there,
                                                or with --list, one line per identity

git-filter-repo imports this file too, and calls on_commit, on_tag, on_blob and
on_filename. Scanning and replacing share the same rules, so a scan shows what
a rewrite would do.

Every version of every file is read whole, as bytes: text, UTF-16 and binary.
Needs Python 3.8+ and git; standard library only.
"""
import argparse, base64, binascii, collections, os, re, subprocess, sys, time

BINARY_CHOICES = ("stop", "keep", "replace")


# ------------------------------------------------------------------ rules ----

def _core(kind, text, enc):
    """Regex source matching `text`, stored in encoding `enc`."""
    parts = re.split(r"[ \t]+", text) if kind == "name" else [text]
    gap = {"utf-8": rb"[ \t]+", "utf-16-le": rb"(?:[ \t]\x00)+",
           "utf-16-be": rb"(?:\x00[ \t])+"}[enc]
    return gap.join(re.escape(p.encode(enc)) for p in parts)


def _bounded(kind, core, enc):
    """Keep 'ann' out of 'annual' and 'a@x.com' out of 'ba@x.com' or 'a@x.com.au'."""
    if kind == "text":
        return core
    def ch(cls):
        return {"utf-8": cls, "utf-16-le": cls + rb"\x00", "utf-16-be": rb"\x00" + cls}[enc]
    word, mail = rb"[A-Za-z0-9]", rb"[A-Za-z0-9._%+-]"
    if kind == "email":
        return (rb"(?<!" + ch(mail) + rb")" + core +
                rb"(?!" + ch(rb"[A-Za-z0-9-]") + rb"|" + ch(rb"[.]") + ch(word) + rb")")
    left = rb"(?<!" + ch(rb"[A-Za-z0-9@]") + rb")"
    right = rb"(?!" + ch(word) + rb"|(?:" + ch(mail) + rb")*" + ch(rb"@")
    if enc == "utf-8":                      # accented Latin letters
        left += rb"(?<!\xc3[\x80-\xbf])"
        right += rb"|\xc3[\x80-\xbf]"
    return left + core + right + rb")"


class Matcher:
    """All rules as one regex per encoding, so one replacement can't hit another."""

    def __init__(self, rules, bounded=True):
        order = {"email": 0, "name": 1, "text": 2}
        rules = sorted(rules, key=lambda r: (order[r[0]], -len(r[1])))
        self.rx, self.new = {}, {}
        for enc in ("utf-8", "utf-16-le", "utf-16-be"):
            alts = [b"(" + (_bounded(k, _core(k, o, enc), enc) if bounded else _core(k, o, enc)) + b")"
                    for k, o, _ in rules]
            self.rx[enc] = re.compile(b"|".join(alts), re.I) if alts else None
            self.new[enc] = [n.encode(enc) for _, _, n in rules]

    def sub(self, data, enc="utf-8"):
        rx, new = self.rx[enc], self.new[enc]
        return rx.sub(lambda m: new[m.lastindex - 1], data) if rx else data

    def find(self, data, enc="utf-8"):
        return bool(self.rx[enc] and self.rx[enc].search(data))

    def find_any(self, data):
        encs = ("utf-8", "utf-16-le", "utf-16-be") if b"\0" in data else ("utf-8",)
        return any(self.find(data, e) for e in encs)


# ----------------------------------------------------------- agents' lines ----
# The lines coding agents add to commit messages unless told not to. They match
# what dotfiles' git/.config/git/hooks/ai-attribution.py rejects; keep the two
# in step.
_AGENT_EMAILS = (
    rb"[^<>]*@anthropic\.com|[^<>]*@openai\.com|[^<>]*@cursor\.com|[^<>]*@aider\.chat"
    rb"|copilot@github\.com|[^<>]*\+copilot@users\.noreply\.github\.com"
)
_AGENT_NAMES = (
    rb"claude(?: (?:code|opus|sonnet|haiku|fable)\b[^<]*)?|(?:github )?copilot|codex|cursor(?: agent)?"
    rb"|gemini(?: cli)?|opencode|aider\b[^<]*"
)
_CO_AUTHOR = re.compile(
    rb"co-authored-by:\s*(?:(?P<who>[^<]*?)\s*<(?:" + _AGENT_EMAILS + rb")>.*"
    rb"|(?P<name>" + _AGENT_NAMES + rb")\s*(?:<.*)?)", re.I)
_AGENT_DROP = re.compile(
    rb"claude-session:.*"
    rb"|(?:\W*\s)?generated (?:with|by) \[?(?:claude|codex|copilot|github copilot|cursor|gemini)\b.*"
    rb"|made[- ]with:? \[?cursor\b.*", re.I)
# What agent_trailers maps a name to: <agent>:<exact model ID>, with a digit in the ID
ASSISTED_BY = re.compile(r"[a-z0-9-]+:(?=\S*\d)[A-Za-z0-9][A-Za-z0-9._/-]*")


def agent_name(line):
    """The agent a co-author line names, or None if it's a person or another line."""
    m = _CO_AUTHOR.fullmatch(line.rstrip(b" \t\r"))
    if not m:
        return None
    return (m["who"] if m["who"] is not None else m["name"]).strip()


class Rules:
    def __init__(self, path):
        self.opts = {"replace_in_files": "0", "replace_in_paths": "0",
                     "binary_mentions": "stop", "new_name": "", "new_email": "",
                     "agent_lines": "keep"}
        self.rules = []
        self.agent_map = {}                 # lower-case agent name -> b"agent:model", or b"" to drop
        self.renames = []                   # path_renames, as written
        with open(path, encoding="utf-8") as f:
            for line in f:
                kind, a, b = line.rstrip("\n").split("\t")
                if kind == "set":
                    self.opts[a] = b
                elif kind == "agent":
                    self.agent_map[a.lower().encode()] = b.encode()
                elif kind == "path":
                    self.renames.append((a, b))
                else:
                    self.rules.append((kind, a, b))
                    if kind == "email":     # as written in URLs
                        self.rules.append((kind, a.replace("@", "%40"), b.replace("@", "%40")))
        self.in_files = self.opts["replace_in_files"] == "1"
        self.in_paths = self.opts["replace_in_paths"] == "1"
        self.binary = self.opts["binary_mentions"]
        self.fix_agents = self.opts["agent_lines"] == "fix"
        self.new_name = self.opts["new_name"].encode()
        self.emails = {o.lower().encode(): n.encode() for k, o, n in self.rules if k == "email"}
        self.paths = {o.encode(): n.encode() for o, n in self.renames}
        self.all = Matcher(self.rules)
        self.addr = Matcher([r for r in self.rules if r[0] != "name"])
        self.loose = Matcher([r for r in self.rules if r[0] == "email" or " " in r[1]], bounded=False)

    def check(self):
        if self.binary not in BINARY_CHOICES:
            return "binary_mentions must be one of: " + ", ".join(BINARY_CHOICES)
        for key in ("replace_in_files", "replace_in_paths"):
            if self.opts[key] not in ("0", "1"):
                return key + " must be 0 or 1"
        if self.opts["agent_lines"] not in ("keep", "fix"):
            return "agent_lines must be keep or fix"
        if self.agent_map and not self.fix_agents:
            return "agent_trailers is set but agent_lines is keep: set agent_lines=fix"
        for name, to in self.agent_map.items():
            if to and not ASSISTED_BY.fullmatch(to.decode()):
                return ("agent_trailers: '%s' isn't <agent>:<exact model ID>, such as "
                        "claude-code:claude-opus-5-5" % to.decode())
        news = [n for _, _, n in self.rules] + [self.opts["new_name"], self.opts["new_email"]]
        for n in news:
            if self.all.find(n.encode()):
                return "the replacement '%s' itself contains something you are replacing" % n
        return self.check_renames()

    def check_renames(self):
        news = {n for _, n in self.renames}
        for p in [p for pair in self.renames for p in pair]:
            if re.search(r'[\x00-\x1f\x7f"\\]', p):
                return "path_renames: '%s' has a quote, backslash or control character" % clean(p)
            if any(part.lower() in ("", ".", "..", ".git") for part in p.split("/")):
                return "path_renames: '%s' isn't a file's path from the top of the repo" % p
        if len(self.paths) < len(self.renames):
            return "path_renames gives the same old path twice"
        for n in sorted(news):
            if n.encode() in self.paths:
                return "path_renames: '%s' is both an old and a new path" % n
            if any(up.decode() in news for up in parents(n.encode())):
                return "path_renames: '%s' would be inside another new path" % n
            if self.in_paths and self.all.find(n.encode()):
                return "path_renames: '%s' contains something replace_in_paths=1 replaces" % n
        return None

    # What a rewrite does to each kind of thing ------------------------------
    def path(self, name):
        """A file's new path. path_renames wins, and only matches a whole path."""
        if name in self.paths:
            return self.paths[name]
        return self.all.sub(name) if self.in_paths and name else name

    def person(self, name, email):
        new = self.emails.get(email.lower())
        if new is not None:
            return self.all.sub(self.new_name or name), new
        return self.all.sub(name), self.addr.sub(email)

    def message(self, data):
        return self.all.sub(self.agents(data)[0])

    def agents(self, data):
        """(message with agents' lines fixed, names of the agents it couldn't map).

        With agent_lines=fix, each co-author line for an agent becomes the
        Assisted-by line agent_trailers gives it, or goes if that is empty, and
        session links and "Generated with" lines go. Lines for unmapped agents
        stay and are listed. Only whole lines change, wherever they are.
        """
        if not self.fix_agents:
            return data, []
        out, unmapped, changed = [], [], False
        for line in data.split(b"\n"):
            who = agent_name(line)
            if who is not None:
                to = self.agent_map.get(who.lower())
                if to is None:
                    if who.decode("utf-8", "replace") not in unmapped:      # once a message
                        unmapped.append(who.decode("utf-8", "replace"))
                    out.append(line)
                    continue
                changed = True
                if to and b"Assisted-by: " + to not in out:     # one line per model
                    out.append(b"Assisted-by: " + to)
            elif _AGENT_DROP.fullmatch(line.rstrip(b" \t\r")):
                changed = True
            else:
                out.append(line)
        if not changed:
            return data, unmapped
        new = re.sub(rb"\n(?:[ \t]*\n){2,}", b"\n\n", b"\n".join(out)).strip(b"\n")
        return new + (b"\n" if data.endswith(b"\n") else b""), unmapped

    def blob(self, data):
        enc = blob_kind(data)
        if enc != "binary":
            return self.all.sub(data, enc)
        if self.binary == "replace":
            for e in ("utf-8", "utf-16-le", "utf-16-be"):
                data = self.all.sub(data, e)
        return data


def parents(path):
    """The folders a path is in: b'a' and b'a/b' for b'a/b/c'."""
    parts = path.split(b"/")
    return [b"/".join(parts[:i]) for i in range(1, len(parts))]


def blob_kind(data):
    """'utf-8' (any 8-bit text), 'utf-16-le', 'utf-16-be' or 'binary'."""
    if data[:2] == b"\xff\xfe" and data[2:4] != b"\0\0":
        return "utf-16-le"
    if data[:2] == b"\xfe\xff":
        return "utf-16-be"
    return "binary" if b"\0" in data[:8000] else "utf-8"


_PEM = re.compile(rb"-----BEGIN ([A-Z0-9 ]+)-----(.*?)-----END \1-----", re.S)


def encoded_blocks(data):
    """(offset, label, decoded bytes) of each PEM/PGP block: keys, certificates."""
    if b"-----BEGIN " not in data:
        return
    for m in _PEM.finditer(data):
        body = m.group(2).replace(b"\r", b"")
        head, sep, rest = body.lstrip(b"\n").partition(b"\n\n")
        if sep and b":" in head:            # armor headers such as 'Version: ...'
            body = rest
        body = re.sub(rb"\n=[A-Za-z0-9+/]{4}\s*$", b"", body)
        body = re.sub(rb"[^A-Za-z0-9+/=]", b"", body)
        try:
            yield m.start(), m.group(1).decode(), base64.b64decode(body + b"=" * (-len(body) % 4))
        except (binascii.Error, ValueError):
            continue


# -------------------------------------------------- git-filter-repo hooks ----

_rules = None


def _r():
    global _rules
    if _rules is None:
        _rules = Rules(os.environ["GEM_RULES"])
    return _rules


def on_commit(c):
    r = _r()
    c.author_name, c.author_email = r.person(c.author_name, c.author_email)
    c.committer_name, c.committer_email = r.person(c.committer_name, c.committer_email)
    c.message = r.message(c.message)


def on_tag(t):
    r = _r()
    if t.tagger_email is not None:
        t.tagger_name, t.tagger_email = r.person(t.tagger_name or b"", t.tagger_email)
    t.message = r.message(t.message)


def on_blob(b):
    r = _r()
    if r.in_files:
        b.data = r.blob(b.data)


def on_filename(name):
    return _r().path(name)


# ------------------------------------------------------------ reading git ----

def git_cmd(repo, *args):
    """The command line for every git call here. They only read, so they may
    also read repos owned by another account (Windows folders under WSL)."""
    return ["git", "--no-optional-locks", "-c", "safe.directory=*", "-C", repo, *args]


def git(repo, *args):
    p = subprocess.run(git_cmd(repo, *args), stdout=subprocess.PIPE)
    if p.returncode:
        sys.exit("gem_engine: 'git %s' failed in %s" % (args[0], repo))
    return p.stdout


def revs(repo):
    """Everything reachable: all refs, worktree checkouts and every stash."""
    stashes = []
    if subprocess.run(git_cmd(repo, "rev-parse", "-q", "--verify", "refs/stash"),
                      stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0:
        stashes = git(repo, "log", "-g", "--format=%H", "refs/stash").decode().split()
    return ["--all"] + stashes


def objects(repo, which):
    """Yield (id, type, data) for every reachable object of the given types."""
    ids = [l.split(b" ")[0] for l in git(repo, "rev-list", "--objects", *revs(repo)).splitlines()]
    if not ids:
        return
    p = subprocess.run(git_cmd(repo, "cat-file", "--batch-check=%(objecttype) %(objectname)"),
                       input=b"\n".join(ids) + b"\n", stdout=subprocess.PIPE, check=True)
    want = [l.split()[1] for l in p.stdout.splitlines() if l.split()[0].decode() in which]
    p = subprocess.Popen(git_cmd(repo, "cat-file", "--batch"),
                         stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    for oid in want:
        p.stdin.write(oid + b"\n")
        p.stdin.flush()
        head = p.stdout.readline().split()
        if len(head) != 3:
            sys.exit("gem_engine: can't read object %s in %s" % (oid.decode(), repo))
        data = p.stdout.read(int(head[2]))
        p.stdout.read(1)
        yield oid.decode(), head[1].decode(), data
    p.stdin.close()
    if p.wait():
        sys.exit("gem_engine: 'git cat-file' failed in " + repo)


_PERSON = re.compile(rb"^(author|committer|tagger) (.*?) ?<([^>\n]*)> ?(\d+)?", re.M)


def parse(data):
    """[(role, name, email, time)], message of a raw commit or tag."""
    head, _, msg = data.partition(b"\n\n")
    return [(m[1].decode(), m[2], m[3], int(m[4] or 0)) for m in _PERSON.finditer(head)], msg


def history(repo):
    """{blob: (commit, date, subject, path) that added it}, and every path used."""
    added, paths = {}, set()
    out = git(repo, "-c", "core.quotePath=false", "-c", "log.showSignature=false", "log", *revs(repo),
              "--raw", "--no-abbrev", "-m", "--root", "--no-renames", "--no-color", "--no-ext-diff",
              "--format=%x01%h%x09%as%x09%s")
    cur = ("", "", "")
    for line in out.split(b"\n"):
        if line[:1] == b"\x01":
            cur = tuple(x.decode("utf-8", "replace") for x in line[1:].split(b"\t", 2))
            cur = (cur[0][:9],) + cur[1:]
        elif line[:1] == b":":
            meta, _, path = line.partition(b"\t")
            paths.add(path)
            oid = meta.split()[3].decode()
            if set(oid) != {"0"}:
                added[oid] = cur + (path.decode("utf-8", "replace"),)   # older ones overwrite
    return added, paths


def ref_names(repo):
    return git(repo, "for-each-ref", "--format=%(refname)").splitlines()


# ------------------------------------------------------------------ count ----

def plural(n, one, many=None):
    return "%d %s" % (n, one if n == 1 else many or one + "s")


def cmd_count(rules, repo):
    """Line 1: mentions that count. Line 2: what they are. Then one note a line."""
    people = msgs = files = stuck = embedded = agent_msgs = 0
    stuck_ids, unmapped = {}, collections.Counter()
    for oid, typ, data in objects(repo, ("commit", "tag", "blob")):
        if typ == "blob":
            new = rules.blob(data)
            if new != data:
                files += 1
            if rules.all.find_any(new):
                stuck += 1
                stuck_ids[oid] = "binary"
            elif any(rules.all.find_any(d) for _, _, d in encoded_blocks(new)):
                stuck += 1
                stuck_ids[oid] = "inside a key or certificate"
            elif rules.loose.find_any(new):
                embedded += 1
        else:
            who, msg = parse(data)
            people += sum(rules.person(n, e) != (n, e) for _, n, e, _ in who)
            new = rules.message(msg)
            msgs += new != msg
            embedded += rules.loose.find(new)
            left = rules.agents(new)[1]
            agent_msgs += bool(left)
            unmapped.update(left)
    added, paths = history(repo)
    renames = len(paths & set(rules.paths))
    npaths = sum(rules.all.find(p) for p in paths if p not in rules.paths)
    nrefs = [r.decode() for r in ref_names(repo) if rules.all.find(r)]

    total = people + msgs + agent_msgs
    detail = [plural(people, "author/committer/tagger field"), plural(msgs, "message")]
    notes = []
    if agent_msgs:
        detail.append(plural(agent_msgs, "message") + " with an agent agent_trailers doesn't map")
        notes.append("add to agent_trailers: " +
                     ", ".join("'%s' (×%d)" % (clean(n), c) for n, c in by_count(unmapped)))
    if rules.in_files:
        total += files
        detail.append(plural(files, "file version"))
        if stuck and rules.binary != "keep":
            total += stuck
            detail.append(plural(stuck, "file version") + " that can't be changed safely")
    elif files or stuck:
        notes.append("%s mention it and are left as they are (replace_in_files=0)"
                     % plural(files + stuck, "file version"))
    if rules.paths:
        total += renames
        detail.append(plural(renames, "path") + " in path_renames")
    if rules.in_paths:
        total += npaths
        detail.append(plural(npaths, "file path"))
    elif npaths:
        notes.append("%s mention it and are left as they are (replace_in_paths=0)" % plural(npaths, "file path"))
    if rules.in_files and stuck_ids:
        seen = {}
        for oid, why in stuck_ids.items():
            seen[added.get(oid, ("", "", "", oid))[3]] = why
        for path, why in sorted(seen.items())[:20]:
            notes.append("can't be changed safely (%s): %s" % (why, clean(path)))
        if len(seen) > 20:
            notes.append("… and %d more such files" % (len(seen) - 20))
    if embedded:
        notes.append("%s contain it inside a longer word, which isn't replaced; see 'scan'"
                     % plural(embedded, "message or file version", "messages or file versions"))
    for r in nrefs:
        notes.append("branch or tag name mentions it; rename it by hand: " + clean(r))
    print(total)
    print(", ".join(detail))
    for n in notes:
        print(n)


def by_count(counter):
    """Most first, then by name, so the order doesn't change between runs."""
    return sorted(counter.items(), key=lambda x: (-x[1], x[0]))


def cmd_agents(rules, repo):
    """The agents whose lines agent_trailers doesn't map, one 'count<TAB>name' a line."""
    unmapped = collections.Counter()
    for _, _, data in objects(repo, ("commit", "tag")):
        unmapped.update(rules.agents(parse(data)[1])[1])
    for name, n in by_count(unmapped):
        print(n, clean(name), sep="\t")


# ---------------------------------------------------------------- clashes ----

def clashes(rules, repo):
    """{(old path, what is in its way): a commit with both} for path_renames.

    git-filter-repo only notices when one commit changes both files. Otherwise
    one silently replaces the other, so look in every commit's tree. Paths that
    are never there together are fine, such as a file already renamed by hand.
    """
    if not rules.paths:
        return {}
    ask = set(rules.paths) | set(rules.paths.values())
    ask = sorted(ask.union(*(parents(n) for n in rules.paths.values())))
    commits = git(repo, "rev-list", *revs(repo)).split()
    p = subprocess.run(git_cmd(repo, "cat-file", "--batch-check=%(objecttype)"),
                       input=b"".join(c + b":" + a + b"\n" for c in commits for a in ask),
                       stdout=subprocess.PIPE, check=True)
    kinds = p.stdout.splitlines()
    if len(kinds) != len(commits) * len(ask):
        sys.exit("gem_engine: can't list the files in " + repo)
    found = {}
    for i, c in enumerate(commits):
        files, folders = set(), set()
        for a, kind in zip(ask, kinds[i * len(ask):(i + 1) * len(ask)]):
            if kind in (b"blob", b"commit"):    # a commit is a submodule
                files.add(a)
            elif kind == b"tree":
                folders.add(a)
        for old, new in rules.paths.items():
            if old not in files:
                continue
            ways = {new} & (files | folders)
            ways |= {o for o in files if o != old and rules.paths.get(o) == new}
            ways |= {up for up in parents(new) if up in files and up not in rules.paths}
            for way in ways:
                found.setdefault((old, way), c.decode())
    return found


def cmd_clashes(rules, repo):
    """One line for each, for the zsh script."""
    for (old, way), commit in sorted(clashes(rules, repo).items()):
        print("'%s' → '%s': commit %s also has '%s'"
              % (clean(old), clean(rules.paths[old]), commit[:9], clean(way)))


# ---------------------------------------------------------------- patches ----

_HUNK = re.compile(rb"^@@ -\d+(?:,(\d+))? \+\d+(?:,(\d+))? @@")
_NAME_HEADER = re.compile(rb"(--- |\+\+\+ |(?:rename|copy) (?:from|to) )(.*?)(\t?)")
_BOTH_NAMES = re.compile(rb'diff --git (?:a/(.*) b/\1|"a/(.*)" "b/\2")')


def unquoted(name):
    """A path as git quotes it in a patch, without the quotes and octal codes."""
    if name[:1] != b'"':
        return name
    return re.sub(rb"\\([0-7]{3})", lambda m: bytes([int(m[1], 8) & 255]), name[1:-1])


def quoted(name):
    """A path for a patch header, quoted unless it is plain ASCII with no spaces."""
    if re.fullmatch(rb"[!-~]+", name):
        return name
    return b'"' + re.sub(rb"[^ -~]", lambda m: b"\\%03o" % m[0][0], name) + b'"'


def renamed_header(rules, line):
    """A patch's header line with path_renames applied, or None if it names none.

    A 'diff --git' line with two different names stays: for those, git reads the
    names from the 'rename' or 'copy' lines.
    """
    if not rules.paths:
        return None
    m = _BOTH_NAMES.fullmatch(line)
    if m:
        new = rules.paths.get(unquoted(b'"' + m[2] + b'"') if m[1] is None else m[1])
        return new and b"diff --git " + quoted(b"a/" + new) + b" " + quoted(b"b/" + new)
    m = _NAME_HEADER.fullmatch(line)
    if m:
        name, side = unquoted(m[2]), b""
        if m[1] in (b"--- ", b"+++ "):
            side, name = name[:2], name[2:]     # a/ or b/
        new = rules.paths.get(name)
        if new:
            new = quoted(side + new)
            return m[1] + new + (b"" if new[:1] == b'"' else m[3])
    return None


def patch_text(rules, data):
    """Apply the rules to a stash patch the way the rewrite changed the files.

    Only hunk contents and the recorded message change; file headers change only
    with replace_in_paths or path_renames, and binary sections never.
    """
    out, old, new, binary, header = [], 0, 0, False, True
    for line in data.split(b"\n"):
        if old > 0 or new > 0:
            tag, body = line[:1], line[1:]
            if tag == b"\\":
                out.append(line)
                continue
            old -= tag != b"+"
            new -= tag != b"-"
            out.append(tag + (rules.all.sub(body) if rules.in_files else body))
            continue
        m = _HUNK.match(line)
        if m and not binary:
            old, new = int(m[1] or 1), int(m[2] or 1)
        elif line.startswith(b"diff --git "):
            binary = header = False
            new_line = renamed_header(rules, line)
            if new_line:
                line = new_line
            elif rules.in_paths:
                line = rules.all.sub(line)
        elif line.startswith(b"GIT binary patch"):
            binary = True
        elif header and line.startswith(b"# Message: "):
            line = b"# Message: " + rules.message(line[11:])
        elif not binary and line.startswith((b"--- ", b"+++ ", b"rename ", b"copy ")):
            new_line = renamed_header(rules, line)
            if new_line:
                line = new_line
            elif rules.in_paths:
                line = rules.all.sub(line)
        out.append(line)
    return b"\n".join(out)


def cmd_patches(rules, src, dst):
    os.makedirs(dst)
    for name in sorted(os.listdir(src)):
        if name.endswith(".patch"):
            with open(os.path.join(src, name), "rb") as f:
                data = patch_text(rules, f.read())
            with open(os.path.join(dst, name), "wb") as f:
                f.write(data)


# ------------------------------------------------------------------- scan ----

_LOCAL, _DOMAIN = re.compile(rb"[A-Za-z0-9._%+-]+$"), re.compile(rb"(?:[A-Za-z0-9-]+\.)+[A-Za-z]{2,24}")
# user@host things that aren't people: SSH logins, systemd units, image@2x.png
_NOT_TLD = set("service socket timer target mount path slice scope png jpg jpeg gif svg webp ico js mjs ts css "
               "json html md nix sh zsh py lua toml yaml yml conf local lan arpa internal localdomain".split())
_NOT_USER = {"git", "hg", "root", "nixos"}
_GENERIC = set("admin administrator info mail email contact support hello noreply no-reply github git user users "
               "root team dev me name test nobody".split())
_BEFORE_ADDR = re.compile(r"([^\W\d_][\w.'’-]*(?: [^\W\d_][\w.'’-]*){1,3})[\"']?\s*[<(]\s*$")
_NAME_LINE = re.compile(r"""^\W*(?:user\.?)?(?:full|display|user)?_?name["']?\s*[=:]\s*["']?([^\W\d_][\w.'’-]*(?: [^\W\d_][\w.'’-]*){1,3})["',;]*\s*$""", re.I)
_COPYRIGHT = re.compile(r"copyright\s*(?:\(c\)|©)?\s*(?:\d{4}(?:\s*[-–,]\s*(?:\d{4}|present))*)?,?\s*(?:by\s+)?([A-Z][\w.'’-]*(?: [A-Z][\w.'’-]*){1,2})", re.I)
_PACKED = ((b"PK\x03\x04", "zip/Office"), (b"\x1f\x8b", "gzip"), (b"BZh", "bzip2"), (b"\xfd7zXZ", "xz"),
           (b"\x28\xb5\x2f\xfd", "zstd"), (b"7z\xbc\xaf", "7z"), (b"%PDF", "PDF"),
           (b"version https://git-lfs", "Git LFS"))


def clean(s):
    """Printable text only, so file contents can't send codes to the terminal."""
    if isinstance(s, bytes):
        s = s.decode("utf-8", "replace")
    return "".join(c if c.isprintable() else "·" for c in s.replace("\t", "    "))


def addresses(data):
    """(start, end, address) of everything shaped like an email address."""
    for sep in (b"@", b"%40"):
        i = data.find(sep)
        while i >= 0:
            left = _LOCAL.search(data[max(0, i - 64):i])
            right = _DOMAIN.match(data, i + len(sep), i + len(sep) + 255)
            if left and right:
                local = left[0].lstrip(b".%+-")
                if local:
                    yield i - len(local), right.end(), (local + b"@" + right[0]).decode().lower()
            i = data.find(sep, i + len(sep))


def is_person(addr):
    user, _, domain = addr.partition("@")
    return user not in _NOT_USER and domain.rsplit(".", 1)[-1] not in _NOT_TLD


def views(data):
    """(label, readable bytes) for every way text can be stored in a file."""
    kind = blob_kind(data)
    if kind.startswith("utf-16"):
        yield "UTF-16 text", data[2:].decode(kind, "replace").encode("utf-8", "replace")
    elif kind == "binary":
        yield "binary file", data
        if b"@\0" in data or re.search(rb"(?:[ -~]\0){6}", data):
            for off in (0, 1):
                yield "binary file", data[off:].decode("utf-16-le", "replace").encode("utf-8", "replace")
    else:
        yield "", data
        for _, label, raw in encoded_blocks(data):
            yield "inside a %s block" % label.lower(), raw


class Item:
    def __init__(self, title):
        self.title, self.roles, self.times = title, collections.Counter(), []
        self.partners, self.places, self.msgs = collections.Counter(), {}, {}
        self.versions = set()
        self.nmsgs = set()
        self.last = None

    def total(self):
        return sum(self.roles.values()) + len(self.nmsgs) + len(self.versions)


def excerpt(line, a, b, width=150):
    if len(line) <= width:
        return line.strip()
    lo = max(0, a - (width - (b - a)) // 2)
    return ("…" if lo else "") + line[lo:lo + width].strip() + ("…" if lo + width < len(line) else "")


def around(data, a, b, binary):
    """line number, start of line, end of line for the match data[a:b]."""
    if binary:                              # the printable run it sits in
        lo, hi = a, b
        while lo > max(0, a - 60) and 32 <= data[lo - 1] < 127:
            lo -= 1
        while hi < min(len(data), b + 60) and 32 <= data[hi] < 127:
            hi += 1
        return 0, lo, hi
    lo = data.rfind(b"\n", 0, a) + 1
    hi = data.find(b"\n", b)
    return data.count(b"\n", 0, a) + 1, lo, len(data) if hi < 0 else hi


def print_list(people, emails, label):
    """One line per identity: count, where, name, address, label, tab-separated."""
    def field(s):
        return clean(re.sub(r"[\t\r\n]", " ", s))
    rows = collections.Counter()
    for (role, name, email), n in people.items():
        rows[role, field(name), field(email)] += n
    for addr, it in emails.items():
        for where, ids in (("message", it.nmsgs), ("file", it.versions)):
            if ids:
                rows[where, "", field(addr)] += len(ids)
    order = ("author", "committer", "tagger", "message", "file")
    for (where, name, addr), n in sorted(rows.items(), key=lambda r: (order.index(r[0][0]), -r[1], r[0])):
        print(n, where, name, addr, field(label), sep="\t")


def cmd_scan(rules, a):
    repo, limit = a.repo, None if a.all else a.examples
    added, paths = ({}, set()) if a.list else history(repo)     # the list shows no paths
    people = collections.Counter()          # (role, name, address) -> times used
    emails, names = {}, {}
    lookalikes = collections.Counter()
    candidates, packed = set(), collections.defaultdict(set)
    agent_lines = collections.Counter()     # (agent's name, or the dropped line's kind) -> messages

    tips = collections.defaultdict(set)     # blob -> branches whose newest commit has it
    heads = b"" if a.list else git(repo, "for-each-ref", "--format=%(objectname) %(refname:short) %(symref)",
                                   "refs/heads", "refs/remotes")
    for line in heads.decode("utf-8", "replace").splitlines():
        oid, ref, symref = line.split(" ", 2)
        if not symref:
            for l in git(repo, "ls-tree", "-r", oid).splitlines():
                tips[l.split()[2].decode()].add(ref)

    def item(table, key, title=None):
        return table.setdefault(key, Item(title or key))

    def hit(it, oid, typ, meta, label, data, s, e):
        """Record one match in a message (typ != blob) or a file."""
        n, lo, hi = around(data, s, e, label == "binary file")
        if it.last == (oid, label, lo):     # a second match on the same line
            return
        it.last = (oid, label, lo)
        line = data[lo:hi].decode("utf-8", "replace").rstrip("\r")
        pre = len(data[lo:s].decode("utf-8", "replace"))
        text = excerpt(line, pre, pre + len(data[s:e].decode("utf-8", "replace")))
        if typ != "blob":
            it.nmsgs.add(oid)
            g = it.msgs.setdefault(text, [0, meta, line])
            g[0] += 1
            return
        it.versions.add(oid)
        commit, date, subject, path = added.get(oid, ("", "", "", "(unknown path)"))
        key = (path, label, text)
        g = it.places.get(key)
        if g is None:
            g = it.places[key] = {"ids": set(), "date": "", "now": set(), "first": date}
        g["ids"].add(oid)
        g["now"] |= tips.get(oid, set())
        g["first"] = min(g["first"], date)
        if date >= g["date"]:
            ctx = ([], [])
            if label in ("", "UTF-16 text") and a.context:
                before = data[max(0, lo - 2000):max(0, lo - 1)].split(b"\n") if lo else []
                after = data[hi + 1:hi + 2000].split(b"\n") if hi < len(data) else []
                ctx = (before[-a.context:], after[:a.context])
            g.update(date=date, commit=commit, subject=subject, line=n, ctx=ctx, raw=line)

    # Pass 1: people on commits and tags, every address, names next to addresses
    for oid, typ, data in objects(repo, ("commit", "tag", "blob")):
        if typ != "blob":
            who, msg = parse(data)
            for line in set(msg.split(b"\n")):
                name = agent_name(line)
                if name is not None:
                    agent_lines["co-author", name.decode("utf-8", "replace")] += 1
                elif _AGENT_DROP.fullmatch(line.rstrip(b" \t\r")):
                    agent_lines["other", line.split(b":")[0][:40].decode("utf-8", "replace").strip()] += 1
            day = time.strftime("%Y-%m-%d", time.gmtime(who[-1][3])) if who else ""
            meta = (oid[:7], day, clean(msg.split(b"\n")[0])[:60])
            for role, name, email, t in who:
                nm, em = name.decode("utf-8", "replace"), email.decode("utf-8", "replace").lower()
                people[role, nm, em] += 1
                for table, key, title, other in ((emails, em, em, nm), (names, nm.lower(), nm, em)):
                    if key:
                        it = item(table, key, title)
                        it.roles[role] += 1
                        it.times.append(day)
                        it.partners[other or "(empty)"] += 1
            sources = [("", msg)]
        else:
            meta = None
            sources = list(views(data))
            for magic, label in _PACKED:
                if data.startswith(magic):
                    packed[label].add(added.get(oid, ("", "", "", oid))[3])
        for label, text in sources:
            for s, e, addr in addresses(text):
                if not is_person(addr) and addr not in emails and addr.encode() not in rules.emails:
                    lookalikes[addr] += 1
                    continue
                hit(item(emails, addr), oid, typ, meta, label, text, s, e)
                lo = max(text.rfind(b"\n", 0, s) + 1, s - 120)     # long lines are slow
                m = _BEFORE_ADDR.search(text[lo:s].decode("utf-8", "replace"))
                if m:
                    candidates.add(m[1])
                if label != "binary file":  # 'name = …' within three lines of it
                    near = text[max(0, s - 300):e + 300].split(b"\n")
                    for l in near:
                        m = _NAME_LINE.match(l.decode("utf-8", "replace"))
                        if m:
                            candidates.add(m[1])
            if typ == "blob" and label == "":
                for m in _COPYRIGHT.finditer(text.decode("utf-8", "replace")) if b"opyright" in text or b"OPYRIGHT" in text else ():
                    candidates.add(m[1])

    if a.list:
        print_list(people, emails, a.label or repo)
        return

    # Terms for pass 2. For your own identities also parts and joined forms.
    terms = {}                              # lower-case text -> (title, whole word?)
    for n in [i.title for i in names.values()] + sorted(candidates):
        if " " in n.strip():
            terms.setdefault(n.lower(), (n, True))
    mine_mail = [o for k, o, _ in rules.rules if k == "email" and "@" in o]
    mine_name = [o for k, o, _ in rules.rules if k == "name"]
    if not mine_mail and not mine_name:     # no settings yet: whoever git says you are
        for key, lst in (("user.email", mine_mail), ("user.name", mine_name)):
            p = subprocess.run(git_cmd(repo, "config", key), stdout=subprocess.PIPE)
            if p.stdout.strip():
                lst.append(p.stdout.decode().strip())
    for em in mine_mail:                    # names used with your addresses are yours
        it = emails.get(em.lower())
        if it:
            mine_name += [n for n in it.partners if n != "(empty)"]
        local = em.split("@")[0].split("+")[-1]
        if len(local) >= 4 and local.lower() not in _GENERIC:
            terms.setdefault(local.lower(), (local, False))
    for n in mine_name:
        terms.setdefault(n.lower(), (n, True))
        words = n.split()
        for w in words:
            if len(w) >= 3:
                terms.setdefault(w.lower(), (w, True))
        if len(words) > 1:
            for sep in ("", ".", "_", "-"):
                terms.setdefault(sep.join(words).lower(), (sep.join(words), False))
            t = "%s, %s" % (words[-1], " ".join(words[:-1]))
            terms.setdefault(t.lower(), (t, True))
    for k, o, _ in rules.rules:
        if k == "text":
            terms[o.lower()] = (o, False)
    for t in a.term or []:
        terms[t.lower()] = (t, False)
    asked = {t.lower() for t in a.term or []}

    # Pass 2: every term, in every message and file
    finders = []
    for key, (title, whole) in terms.items():
        core = _core("name", title, "utf-8")
        if whole:
            core = rb"(?<![A-Za-z0-9])" + core + rb"(?![A-Za-z0-9])"
        finders.append((key, title, re.compile(core, re.I)))
    if finders:
        quick = re.compile(b"|".join(_core("name", t, "utf-8") for _, t, _ in finders), re.I)
        for oid, typ, data in objects(repo, ("commit", "tag", "blob")):
            if typ != "blob":
                who, msg = parse(data)
                day = time.strftime("%Y-%m-%d", time.gmtime(who[-1][3])) if who else ""
                meta, sources = (oid[:7], day, clean(msg.split(b"\n")[0])[:60]), [("", msg)]
            else:
                meta, sources = None, views(data)
            for label, text in sources:
                if not quick.search(text):
                    continue
                mails = [(s, e) for s, e, _ in addresses(text)]
                for key, title, rx in finders:
                    for m in rx.finditer(text):
                        # part of an address already listed above
                        if key not in asked and any(s <= m.start() and m.end() <= e for s, e in mails):
                            continue
                        hit(item(names, key, title), oid, typ, meta, label, text, m.start(), m.end())

    # ---- report
    def verdict(old, new, kept):
        if new != old:
            return "→ " + clean(excerpt(new, 0, 0))
        return kept

    def show(it, is_mail):
        print()
        print("● " + clean(it.title))
        if it.roles:
            when = sorted(t for t in it.times if t)
            print("    on commits   " + ", ".join("%s ×%d" % x for x in it.roles.most_common()) +
                  ("   %s to %s" % (when[0], when[-1]) if when else ""))
            print("                 with %s: %s" % ("name" if is_mail else "address",
                  ", ".join("%s ×%d" % (clean(n), c) for n, c in it.partners.most_common(5))))
            if is_mail:
                samples = [(rules.person(n.encode(), it.title.encode()), (n.encode(), it.title.encode()))
                           for n in it.partners if n != "(empty)"][:3]
            else:
                samples = [(rules.person(it.title.encode(), m.encode()), (it.title.encode(), m.encode()))
                           for m in it.partners][:3]
            for new, old in samples:
                was = "%s <%s>" % (clean(old[0]), clean(old[1]))
                print("                 " + (was + " → %s <%s>" % (clean(new[0]), clean(new[1]))
                                            if new != old else was + "   stays"))
        if it.msgs:
            print("    in messages  %s" % plural(len(it.nmsgs), "commit or tag", "commits and tags"))
            rows = sorted(it.msgs.items(), key=lambda x: x[1][1][1], reverse=True)
            for text, (n, meta, line) in rows[:limit]:
                print("      %s %s  %s%s" % (meta[0], meta[1], meta[2], "  (+%d more like it)" % (n - 1) if n > 1 else ""))
                print("          " + clean(text))
                new = rules.message(line.encode("utf-8", "surrogateescape")).decode("utf-8", "replace")
                print("          " + verdict(line, new, "stays"))
            if limit and len(rows) > limit:
                print("      … %d more different lines (-a shows all)" % (len(rows) - limit))
        if it.places:
            rows = sorted(it.places.items(), key=lambda x: (bool(x[1]["now"]), x[1]["date"]), reverse=True)
            print("    in files     %s, %s" % (plural(len(it.versions), "file version"),
                  plural(len({p for p, _, _ in it.places}), "path")))
            for (path, label, text), g in rows[:limit]:
                on = sorted(g["now"], key=lambda b: (b not in ("main", "master"), b.startswith("origin/"), b))
                state = "only in history"
                if on:
                    state = "current on " + clean(", ".join(on[:3])) + (" and %d more" % (len(on) - 3) if len(on) > 3 else "")
                span = g["first"] if g["first"] == g["date"] else "%s to %s" % (g["first"], g["date"])
                print("      %s%s   [%s%s]" % (clean(path), ":%d" % g["line"] if g["line"] else "",
                      state, ", " + label if label else ""))
                print("        %s, %s; last in %s %s" % (span, plural(len(g["ids"]), "version"),
                      g["commit"], clean(g["subject"])[:60]))
                for l in g["ctx"][0]:
                    print("          | " + clean(excerpt(l.decode("utf-8", "replace"), 0, 0)))
                print("          > " + clean(text))
                for l in g["ctx"][1]:
                    print("          | " + clean(excerpt(l.decode("utf-8", "replace"), 0, 0)))
                raw = g["raw"].encode("utf-8", "surrogateescape")
                if label.startswith("inside"):
                    print("          can't be edited: it is encoded in the block; replace the key or certificate")
                elif not rules.in_files:
                    print("          stays (replace_in_files=0)" if rules.rules else "          stays")
                elif label == "binary file" and rules.binary != "replace":
                    print("          stays (binary file; binary_mentions=%s)" % rules.binary)
                else:
                    print("          " + verdict(g["raw"], rules.all.sub(raw).decode("utf-8", "replace"), "stays"))
            if limit and len(rows) > limit:
                print("      … %d more different lines (-a shows all)" % (len(rows) - limit))

    own = {m.lower() for m in mine_mail}
    ownn = {n.lower() for n in mine_name} | asked
    print("=" * 78)
    print("SCAN  %s" % clean(a.label or repo))
    print("      %s, %s" % (plural(len(emails), "address", "addresses"), plural(sum(i.total() > 0 for i in names.values()), "name or term", "names and terms")))
    for title, table, mine, is_mail in (("EMAIL ADDRESSES", emails, own, True), ("NAMES AND TERMS", names, ownn, False)):
        print("\n" + title + "\n" + "-" * len(title))
        rows = [(k, i) for k, i in table.items() if i.total()]
        if not rows:
            print("none")
        for k, i in sorted(rows, key=lambda x: (x[0] not in mine, not x[1].roles, -x[1].total(), x[0])):
            show(i, is_mail)

    if agent_lines and not a.list:
        print("\nAGENTS' LINES  (messages with each; agent_lines=%s)" % rules.opts["agent_lines"])
        for (kind, name), n in sorted(agent_lines.items(), key=lambda x: -x[1]):
            if kind == "other":
                what = "removed" if rules.fix_agents else "stays"
                print("  %s ×%d   %s" % (clean(name), n, what))
                continue
            to = rules.agent_map.get(name.lower().encode())
            if not rules.fix_agents:
                what = "stays"
            elif to is None:
                what = "NOT MAPPED: add it to agent_trailers"
            else:
                what = "→ Assisted-by: " + to.decode() if to else "removed"
            print("  Co-authored-by: %s ×%d   %s" % (clean(name), n, what))

    every = re.compile(b"|".join([_core("name", t, "utf-8") for _, t, _ in finders] +
                                 [re.escape(e.encode()) for e in emails]) or rb"(?!)", re.I)
    in_way = clashes(rules, repo)
    for title, found in (("FILE PATHS", sorted((p for p in paths if p in rules.paths or every.search(p)),
                                               key=lambda p: (p not in rules.paths, p))),
                         ("BRANCH AND TAG NAMES", sorted(r for r in ref_names(repo) if every.search(r)))):
        if found:
            print("\n" + title + "\n" + "-" * len(title))
            for p in found[:None if a.all else 20]:
                new = rules.path(p) if title == "FILE PATHS" else p
                print("  " + clean(p) + ("  → " + clean(new) if new != p else ""))
                for (old, way), commit in sorted(in_way.items()) if title == "FILE PATHS" else ():
                    if old == p:
                        print("      CAN'T BE RENAMED: commit %s also has %s" % (commit[:9], clean(way)))
            if not a.all and len(found) > 20:
                print("  … %d more (-a shows all)" % (len(found) - 20))
    if lookalikes:
        print("\nNOT TREATED AS PEOPLE  (logins, units, file names)")
        top = lookalikes.most_common(None if a.all else 12)
        print("  " + ", ".join("%s ×%d" % (clean(k), n) for k, n in top) +
              (", …" if len(lookalikes) > len(top) else ""))
    if packed:
        print("\nNOT SEARCHED INSIDE  (compressed, or stored outside Git)")
        for label, ps in sorted(packed.items()):
            ps = sorted(ps)
            print("  %s: %s%s" % (label, ", ".join(clean(p) for p in ps[:8]), ", … %d more" % (len(ps) - 8) if len(ps) > 8 else ""))
    print()


# ------------------------------------------------------------------- main ----

def main():
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    p = argparse.ArgumentParser(prog="gem_engine.py")
    sub = p.add_subparsers(dest="cmd", required=True)
    for name, args in (("check", ()), ("count", ("repo",)), ("agents", ("repo",)),
                       ("clashes", ("repo",)), ("patches", ("src", "dst")), ("scan", ("repo",))):
        s = sub.add_parser(name)
        s.add_argument("rules")
        for x in args:
            s.add_argument(x)
        if name == "scan":
            s.add_argument("-t", "--term", action="append")
            s.add_argument("-n", "--examples", type=int, default=5)
            s.add_argument("-C", "--context", type=int, default=1)
            s.add_argument("-a", "--all", action="store_true")
            s.add_argument("-l", "--list", action="store_true")
            s.add_argument("--label")
    a = p.parse_args()
    rules = Rules(a.rules)
    bad = rules.check()
    if bad:
        sys.exit("gem_engine: " + bad)
    if a.cmd == "count":
        cmd_count(rules, a.repo)
    elif a.cmd == "agents":
        cmd_agents(rules, a.repo)
    elif a.cmd == "clashes":
        cmd_clashes(rules, a.repo)
    elif a.cmd == "patches":
        cmd_patches(rules, a.src, a.dst)
    elif a.cmd == "scan":
        cmd_scan(rules, a)


if __name__ == "__main__":
    try:
        main()
    except BrokenPipeError:
        os._exit(0)
