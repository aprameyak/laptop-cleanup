#!/usr/bin/env python3
import argparse
import atexit
import glob
import json
import os
import shutil
import stat
import subprocess
import sys
import time
from collections import defaultdict
from pathlib import Path

VERSION = "3.0.0"

ART_NAMES = [
    "node_modules", "__pycache__", ".pytest_cache", ".mypy_cache", ".tox", ".venv", "venv",
    ".gradle", ".dart_tool", ".turbo", ".parcel-cache", ".next", ".nuxt", ".svelte-kit",
    ".angular", ".terraform", "Pods", "DerivedData", "target", "build", "dist", "out",
]
SKIP_DIRS = {"library", "applications", "appdata", "snap", "$recycle.bin", "system volume information",
              "program files", "program files (x86)", "programdata", "lost+found", "system32", "windows"}
DOCUMENTS = {
    ".pdf", ".doc", ".docx", ".xls", ".xlsx", ".ppt", ".pptx", ".key", ".pages", ".numbers",
    ".psd", ".sketch", ".fig", ".md", ".txt", ".csv", ".json", ".sql", ".odt", ".ods",
}
CREDENTIAL_SUFFIXES = (".pem", ".key", ".kdbx", ".pfx", ".p12", ".ppk")
CREDENTIAL_PREFIXES = ("id_rsa", "id_ed25519", "id_ecdsa", ".env")

PROTECTED_COMMON = [
    "Documents", "Desktop", "Pictures", "Music", "Public", "Videos", "Movies", ".ssh", ".gnupg",
    ".aws", ".kube", ".docker", ".config/gcloud", ".local/share/keyrings", "Dropbox",
    "Google Drive", "OneDrive", "iCloud",
]
PROTECTED_MAC = [
    "Library/Mail", "Library/Messages", "Library/Keychains", "Library/Application Support",
    "Library/Mobile Documents", "Library/CloudStorage", "Library/Safari",
]
PROTECTED_WIN = ["AppData/Roaming", "Contacts", "Favorites", "Saved Games", "Links", "NTUSER.DAT", "System32", "Windows"]

KINDS = [
    ("cache", "Caches", "rebuild themselves automatically"),
    ("project", "Project folders", "reinstall or rebuild with the project's tools"),
    ("download", "Old downloads", "files you may still want"),
    ("trash", "Trash", "already deleted once"),
]

STATE_NAME = ".laptop-cleanup"
SNAPSHOT_MAX_AGE = 24 * 3600


class Item:
    def __init__(self, kb, kind, mode, label, path):
        self.kb = kb
        self.kind = kind
        self.mode = mode
        self.label = label
        self.path = path
        self.risks = []
        self.id = 0
        self.mtime = 0

    def as_dict(self):
        return {
            "id": self.id, "kind": self.kind, "label": self.label, "path": self.path,
            "mode": self.mode, "kb": self.kb, "risks": self.risks, "risky": bool(self.risks),
            "mtime": self.mtime,
        }


class Ctx:
    pass


C = Ctx()


def die(code, msg):
    print("cleanup: " + msg, file=sys.stderr)
    sys.exit(code)


def hr(kb):
    if kb >= 1048576:
        return "%.1f GB" % (kb / 1048576)
    if kb >= 1024:
        return "%d MB" % round(kb / 1024)
    return "%d KB" % kb


def short(path):
    home = str(C.home)
    return "~" + path[len(home):] if path.startswith(home) else path


def is_link(path):
    try:
        if os.path.islink(path):
            return True
        junction = getattr(os.path, "isjunction", None)
        return bool(junction and junction(path))
    except OSError:
        return False


def entry_is_link(entry):
    try:
        if entry.is_symlink():
            return True
        junction = getattr(entry, "is_junction", None)
        return bool(junction and junction())
    except OSError:
        return False


def disk_bytes(st):
    blocks = getattr(st, "st_blocks", None)
    return blocks * 512 if blocks is not None else st.st_size


def size_kb(path):
    try:
        st = os.lstat(path)
    except OSError:
        return 0
    if not stat.S_ISDIR(st.st_mode) or is_link(path):
        return disk_bytes(st) // 1024
    total = 0
    stack = [path]
    while stack:
        current = stack.pop()
        try:
            with os.scandir(current) as it:
                for e in it:
                    try:
                        if entry_is_link(e) or not e.is_dir(follow_symlinks=False):
                            total += disk_bytes(e.stat(follow_symlinks=False))
                        else:
                            stack.append(e.path)
                    except OSError:
                        continue
        except OSError:
            continue
    return total // 1024


def free_kb():
    return shutil.disk_usage(str(C.home)).free // 1024


def resolve_parent(path):
    parent = os.path.realpath(os.path.dirname(os.path.abspath(path)))
    return os.path.join(parent, os.path.basename(path))


def read_lines(path):
    try:
        with open(path, encoding="utf-8") as f:
            return [line.rstrip("\r\n") for line in f if line.strip()]
    except OSError:
        return []


def git(args, cwd):
    if not shutil.which("git"):
        return None
    try:
        return subprocess.run(["git"] + args, cwd=cwd, capture_output=True, text=True, timeout=15)
    except (OSError, subprocess.SubprocessError):
        return None


def git_ignored(path):
    r = git(["check-ignore", "-q", "--", os.path.basename(path)], os.path.dirname(path))
    return bool(r and r.returncode == 0)


def in_git_repo(directory):
    cache = C.repo_cache
    if directory not in cache:
        r = git(["rev-parse", "--is-inside-work-tree"], directory)
        cache[directory] = bool(r and r.returncode == 0)
    return cache[directory]


def git_tracked(path):
    if not in_git_repo(os.path.dirname(path)):
        return False
    r = git(["ls-files", "--error-unmatch", "--", os.path.basename(path)], os.path.dirname(path))
    return bool(r and r.returncode == 0)


def git_dirty(directory):
    inside = git(["rev-parse", "--is-inside-work-tree"], directory)
    if not inside or inside.returncode != 0:
        return False
    r = git(["status", "--porcelain"], directory)
    return bool(r and r.stdout.strip())


def has_any(directory, patterns):
    return any(glob.glob(os.path.join(glob.escape(directory), p)) for p in patterns)


def protected_list():
    items = list(PROTECTED_COMMON)
    if sys.platform == "darwin":
        items += PROTECTED_MAC
    if sys.platform == "win32":
        items += PROTECTED_WIN
    return [[part.casefold() for part in p.split("/")] for p in items]


def refusal(path):
    parent = os.path.realpath(os.path.dirname(os.path.abspath(path)))
    full = os.path.join(parent, os.path.basename(path))
    try:
        rel = Path(full).relative_to(C.home)
    except ValueError:
        return "outside your home folder"
    parts = rel.parts
    if len(parts) < 2:
        return "too close to your home folder root"
    name = parts[-1].lower()
    if name.startswith(CREDENTIAL_PREFIXES) or name.endswith(CREDENTIAL_SUFFIXES):
        return "looks like a credential file"
    key = [p.casefold() for p in parts]
    for prot in C.protected:
        if key[:len(prot)] == prot:
            return "inside a protected folder"
        if prot[:len(key)] == key:
            return "contains a protected folder"
    fullp = Path(full)
    for v in C.exclude:
        vp = Path(v)
        if fullp == vp or vp in fullp.parents:
            return "excluded"
    if git_tracked(full):
        return "tracked by git"
    return None


def recently_edited(parent, exclude, days):
    cut = time.time() - days * 86400
    stack = [(parent, 0)]
    while stack:
        d, depth = stack.pop()
        try:
            with os.scandir(d) as it:
                for e in it:
                    if e.path == exclude or e.name in ("node_modules", ".git"):
                        continue
                    try:
                        if entry_is_link(e):
                            continue
                        if e.is_dir(follow_symlinks=False):
                            if depth < 1:
                                stack.append((e.path, depth + 1))
                        elif e.stat(follow_symlinks=False).st_mtime > cut:
                            return True
                    except OSError:
                        continue
        except OSError:
            continue
    return False


def modified_within(path, minutes, depth=3):
    cut = time.time() - minutes * 60
    stack = [(path, 0)]
    while stack:
        d, level = stack.pop()
        try:
            with os.scandir(d) as it:
                for e in it:
                    try:
                        if entry_is_link(e):
                            continue
                        if e.stat(follow_symlinks=False).st_mtime > cut:
                            return True
                        if e.is_dir(follow_symlinks=False) and level < depth:
                            stack.append((e.path, level + 1))
                    except OSError:
                        continue
        except OSError:
            continue
    return False


def artifact_eligible(path):
    base = os.path.basename(path)
    parent = os.path.dirname(path)
    if base == "node_modules":
        return os.path.isfile(os.path.join(parent, "package.json")) or git_ignored(path)
    if base in (".venv", "venv"):
        return os.path.isfile(os.path.join(path, "pyvenv.cfg"))
    if base == "target":
        return has_any(parent, ["Cargo.toml", "pom.xml"]) or git_ignored(path)
    if base == ".gradle":
        return has_any(parent, ["build.gradle*", "settings.gradle*"]) or git_ignored(path)
    if base == "Pods":
        return os.path.isfile(os.path.join(parent, "Podfile"))
    if base in (".next", ".nuxt", ".svelte-kit", ".angular"):
        return os.path.isfile(os.path.join(parent, "package.json")) or git_ignored(path)
    if base == ".terraform":
        return has_any(parent, ["*.tf"]) or git_ignored(path)
    if base in ("build", "dist", "out"):
        return git_ignored(path)
    return True


def find_projects():
    cut = time.time() - C.stale_days * 86400
    recent_cut = time.time() - C.recent_days * 86400
    artifacts, tagged = [], []
    stack = [(str(C.home), 0)]
    while stack:
        d, depth = stack.pop()
        try:
            with os.scandir(d) as it:
                entries = list(it)
        except OSError:
            continue
        for e in entries:
            try:
                if entry_is_link(e) or not e.is_dir(follow_symlinks=False):
                    continue
                name = e.name
                if name in ART_NAMES:
                    if e.stat(follow_symlinks=False).st_mtime < cut:
                        artifacts.append(e.path)
                    continue
                if name.startswith(".") or name.lower() in SKIP_DIRS:
                    continue
                if os.path.isfile(os.path.join(e.path, "CACHEDIR.TAG")):
                    if e.stat(follow_symlinks=False).st_mtime < recent_cut:
                        tagged.append(e.path)
                    continue
                if depth + 1 < C.depth:
                    stack.append((e.path, depth + 1))
            except OSError:
                continue
    return artifacts[:200], tagged[:100]


def emit(items, kind, mode, label, path):
    if "\t" in path or "\n" in path or not os.path.lexists(path):
        return
    item = Item(size_kb(path), kind, mode, label, path)
    try:
        item.mtime = os.lstat(path).st_mtime
    except OSError:
        return
    items.append(item)


def collect():
    home = C.home
    items = []
    env_cache = os.environ.get("XDG_CACHE_HOME")
    targets = [
        ("cache", "npm cache", home / ".npm" / "_cacache"),
        ("cache", "Gradle caches", home / ".gradle" / "caches"),
        ("cache", "Cargo registry cache", home / ".cargo" / "registry" / "cache"),
        ("cache", "Go module cache", home / "go" / "pkg" / "mod" / "cache"),
        ("cache", "User cache", Path(env_cache) if env_cache else home / ".cache"),
        ("cache", "Thumbnails", home / ".thumbnails"),
        ("trash", "Trash", home / ".Trash"),
        ("trash", "Trash", home / ".local" / "share" / "Trash" / "files"),
    ]
    if sys.platform == "darwin":
        targets += [
            ("cache", "User caches", home / "Library" / "Caches"),
            ("cache", "User logs", home / "Library" / "Logs"),
            ("cache", "Xcode DerivedData", home / "Library" / "Developer" / "Xcode" / "DerivedData"),
        ]
    if sys.platform == "win32":
        local = Path(os.environ.get("LOCALAPPDATA") or home / "AppData" / "Local")
        targets += [
            ("cache", "Temp files", local / "Temp"),
            ("cache", "npm cache", local / "npm-cache"),
            ("cache", "pip cache", local / "pip" / "Cache"),
            ("cache", "Yarn cache", local / "Yarn" / "Cache"),
            ("cache", "NuGet cache", local / "NuGet" / "v3-cache"),
            ("cache", "Crash dumps", local / "CrashDumps"),
            ("cache", "Shader cache", local / "D3DSCache"),
        ]
    for kind, label, path in targets:
        if path.is_dir() and not is_link(str(path)):
            emit(items, kind, "contents", label, os.path.realpath(str(path)))

    artifacts, tagged = find_projects()
    for path in tagged:
        emit(items, "cache", "self", "Tagged cache", path)

    downloads = home / "Downloads"
    if downloads.is_dir():
        cut = time.time() - C.stale_days * 86400
        count = 0
        try:
            entries = list(os.scandir(str(downloads)))
        except OSError:
            entries = []
        for e in entries:
            try:
                if e.stat(follow_symlinks=False).st_mtime >= cut:
                    continue
            except OSError:
                continue
            if size_kb(e.path) >= C.min_aged_kb:
                emit(items, "download", "self", "Old download", e.path)
                count += 1
                if count >= C.aged_limit:
                    break

    for path in artifacts:
        if artifact_eligible(path) and size_kb(path) >= C.min_artifact_kb:
            emit(items, "project", "self", "Project " + os.path.basename(path), path)

    unknown = []
    try:
        top = list(os.scandir(str(home)))
    except OSError:
        top = []
    for e in top:
        try:
            if e.is_dir(follow_symlinks=False) and not entry_is_link(e):
                emit(unknown, "unknown", "none", "Large folder", e.path)
        except OSError:
            continue
    unknown.sort(key=lambda i: -i.kb)
    items += unknown[:10]
    return dedupe(items)


def dedupe(items):
    keep = []
    for i, a in enumerate(items):
        drop = False
        for j, b in enumerate(items):
            if i == j or b.kind == "unknown":
                continue
            if a.path == b.path:
                if a.kind == "unknown" or j < i:
                    drop = True
            elif a.path.startswith(b.path.rstrip(os.sep) + os.sep):
                drop = True
        if not drop:
            keep.append(a)
    keep.sort(key=lambda i: -i.kb)
    return keep


def assess(item):
    path, base = item.path, os.path.basename(item.path)
    parent = os.path.dirname(path)
    risks = []
    if item.kind == "trash":
        risks.append("cannot be recovered once emptied")
    elif item.kind == "project":
        if base == "node_modules" and not has_any(parent, ["package-lock.json", "yarn.lock", "pnpm-lock.yaml", "bun.lockb"]):
            risks.append("no lockfile, a reinstall may pick different versions")
        if base in (".venv", "venv") and not has_any(parent, ["requirements*.txt", "pyproject.toml", "Pipfile", "poetry.lock"]):
            risks.append("no dependency file, the environment may not be reproducible")
        if base == "target" and not has_any(parent, ["Cargo.lock", "pom.xml"]):
            risks.append("no lockfile, a rebuild may pick different versions")
        if recently_edited(parent, path, C.recent_days):
            risks.append("project edited in the last %d days" % C.recent_days)
        if git_dirty(parent):
            risks.append("project has uncommitted changes")
        if modified_within(path, 60):
            risks.append("changed in the last hour")
    elif item.kind == "download":
        ext = os.path.splitext(base)[1].lower()
        if ext in DOCUMENTS:
            risks.append("looks like a personal document")
        if os.path.isdir(path):
            risks.append("a folder, contents not inspected")
        if os.path.isfile(path) and shutil.which("lsof"):
            try:
                if subprocess.run(["lsof", "--", path], capture_output=True, timeout=15).returncode == 0:
                    risks.append("currently open in a program")
            except (OSError, subprocess.SubprocessError):
                pass
    item.risks = risks


def excluded(path):
    p = Path(path)
    return any(Path(x) == p or Path(x) in p.parents for x in C.exclude)


def scan_items():
    items = [i for i in collect() if not excluded(i.path)]
    for i in items:
        if i.kind != "unknown":
            assess(i)
    deletable = [i for i in items if i.kind != "unknown"]
    for n, i in enumerate(deletable, 1):
        i.id = n
    return deletable, [i for i in items if i.kind == "unknown"]


def snapshot_path():
    return os.path.join(C.state, "last-scan.json")


def save_snapshot(items):
    try:
        os.makedirs(C.state, exist_ok=True)
        with open(snapshot_path(), "w", encoding="utf-8") as f:
            json.dump({"time": time.time(), "home": str(C.home), "findings": [i.as_dict() for i in items]}, f)
    except OSError:
        pass


def load_snapshot():
    try:
        with open(snapshot_path(), encoding="utf-8") as f:
            data = json.load(f)
    except (OSError, ValueError):
        die(1, "no scan found. Run `cleanup.py scan` first.")
    try:
        if time.time() - data["time"] > SNAPSHOT_MAX_AGE or data["home"] != str(C.home):
            die(1, "the last scan is out of date. Run `cleanup.py scan` again.")
        items = []
        for d in data["findings"]:
            it = Item(d["kb"], d["kind"], d["mode"], d["label"], d["path"])
            it.id, it.risks, it.mtime = d["id"], d["risks"], d["mtime"]
            items.append(it)
    except (KeyError, TypeError):
        die(1, "the last scan file is damaged. Run `cleanup.py scan` again.")
    return items


def parse_ids(spec, items):
    ids = set()
    valid = {i.id for i in items}
    for tok in spec.replace(" ", ",").split(","):
        tok = tok.strip().lower()
        if not tok:
            continue
        if tok in ("s", "safe", "all-safe"):
            ids |= {i.id for i in items if not i.risks}
            continue
        if "-" in tok:
            lo, _, hi = tok.partition("-")
            if lo.isdigit() and hi.isdigit():
                ids |= {v for v in valid if int(lo) <= v <= int(hi)}
            continue
        if tok.isdigit() and int(tok) in valid:
            ids.add(int(tok))
    return ids


def print_findings(items, unknown):
    total = sum(i.kb for i in items)
    print("Found %s you can free. Nothing is deleted until you choose.\n" % hr(total))
    by_kind = defaultdict(list)
    for i in items:
        by_kind[i.kind].append(i)
    for kind, title, hint in KINDS:
        group = by_kind.get(kind)
        if not group:
            continue
        print("%s (%s)" % (title, hint))
        for i in group:
            where = "" if i.mode == "contents" else "  " + short(i.path)
            print("  %3d  %-9s %s%s" % (i.id, hr(i.kb), i.label, where))
            for r in i.risks:
                print("         ! " + r)
        print()
    for i in unknown[:3]:
        print("Not touched, large and unclassified: %s  %s" % (hr(i.kb), short(i.path)))
    if unknown:
        print()


def on_rm_error(func, path, _exc):
    try:
        os.chmod(path, stat.S_IWRITE | stat.S_IREAD | stat.S_IEXEC)
        func(path)
    except OSError:
        pass


def delete_path(path):
    try:
        if is_link(path):
            try:
                os.unlink(path)
            except OSError:
                os.rmdir(path)
        elif os.path.isdir(path):
            if sys.version_info >= (3, 12):
                shutil.rmtree(path, onexc=on_rm_error)
            else:
                shutil.rmtree(path, onerror=lambda f, p, e: on_rm_error(f, p, e))
        else:
            try:
                os.remove(path)
            except PermissionError:
                os.chmod(path, stat.S_IWRITE)
                os.remove(path)
    except OSError:
        pass
    return not os.path.lexists(path)


def remove_one(path, label, result):
    reason = refusal(path)
    if reason:
        result["skipped"].append({"path": path, "reason": reason})
        return
    kb = size_kb(path)
    if C.apply and not delete_path(path):
        result["failed"].append(path)
        return
    if C.apply:
        try:
            with open(os.path.join(C.state, "log.tsv"), "a", encoding="utf-8") as f:
                f.write("%s\t%d\t%s\n" % (time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), kb, path))
        except OSError:
            pass
    result["by_label"][label] += kb
    result["count"] += 1


def changed_since_scan(item):
    try:
        return os.lstat(item.path).st_mtime != item.mtime
    except OSError:
        return True


def delete_items(selected):
    result = {"by_label": defaultdict(int), "count": 0, "skipped": [], "failed": []}
    before = free_kb()
    for item in selected:
        if item.kind == "unknown" or not os.path.lexists(item.path):
            continue
        if item.risks and not C.allow_risky:
            result["skipped"].append({"path": item.path, "reason": "has warnings, needs --allow-risky after the user confirms"})
            continue
        if item.mode == "self" and changed_since_scan(item):
            result["skipped"].append({"path": item.path, "reason": "changed since the scan, scan again"})
            continue
        if item.mode == "self":
            remove_one(item.path, item.label, result)
        elif item.mode == "contents" and os.path.isdir(item.path) and not is_link(item.path):
            try:
                children = [e.path for e in os.scandir(item.path)]
            except OSError:
                continue
            for child in children:
                remove_one(child, item.label, result)
    result["free_before"] = before
    result["free_after"] = free_kb()
    return result


def print_result(result):
    total = sum(result["by_label"].values())
    if C.json:
        print(json.dumps({
            "applied": C.apply, "cleared_kb": total, "items": result["count"],
            "by_label": dict(result["by_label"]), "skipped": result["skipped"],
            "failed": result["failed"], "free_kb_before": result["free_before"],
            "free_kb_after": result["free_after"],
        }, indent=2))
        return
    verb = "Cleared" if C.apply else "Would clear"
    if not result["count"]:
        print("Nothing was removed.")
    else:
        print("%s %s" % (verb, hr(total)))
        for label, kb in sorted(result["by_label"].items(), key=lambda kv: -kv[1]):
            print("  %-9s %s" % (hr(kb), label))
    for s in result["skipped"][:5]:
        print("Skipped %s (%s)" % (short(s["path"]), s["reason"]))
    if result["failed"]:
        print("Could not remove %d items (permissions or in use)" % len(result["failed"]))
    print("Free space: %s -> %s" % (hr(result["free_before"]), hr(result["free_after"])))
    if not C.apply:
        print("Dry run: nothing was deleted.")


def release():
    try:
        shutil.rmtree(C.lock)
    except OSError:
        pass


def pid_alive(pid):
    if sys.platform == "win32":
        return False
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False
    except OSError:
        return True


def acquire_lock():
    os.makedirs(C.state, exist_ok=True)
    C.lock = os.path.join(C.state, "lock")
    for _ in range(2):
        try:
            os.mkdir(C.lock)
            break
        except FileExistsError:
            pids = read_lines(os.path.join(C.lock, "pid"))
            age = time.time() - os.path.getmtime(C.lock) if os.path.exists(C.lock) else 0
            alive = bool(pids) and pids[0].isdigit() and pid_alive(int(pids[0]))
            if alive or (sys.platform == "win32" and age < 6 * 3600):
                die(1, "another run is active")
            release()
    else:
        die(1, "cannot take the lock")
    with open(os.path.join(C.lock, "pid"), "w") as f:
        f.write(str(os.getpid()))
    atexit.register(release)


def interactive_session():
    items, unknown = scan_items()
    save_snapshot(items)
    if not items:
        print("Nothing to clean.")
        return
    print_findings(items, unknown)
    try:
        reply = input("Delete which? [numbers like 1,3,5-7 / s = everything without a warning / Enter = none] ")
    except EOFError:
        return
    chosen = parse_ids(reply, items)
    if not chosen:
        print("Nothing deleted.")
        return
    selected = [i for i in items if i.id in chosen]
    risky = [i for i in selected if i.risks]
    if risky:
        print("\nYou picked items with warnings:")
        for i in risky:
            print("  %d  %s  %s" % (i.id, i.label, short(i.path)))
            for r in i.risks:
                print("       ! " + r)
        try:
            if input("Delete them anyway? [y/N] ").strip().lower() != "y":
                selected = [i for i in selected if not i.risks]
        except EOFError:
            selected = [i for i in selected if not i.risks]
    acquire_lock()
    C.allow_risky = True
    print_result(delete_items(selected))


def parse():
    p = argparse.ArgumentParser(
        prog="cleanup.py",
        description="Finds disk space you can free and deletes only what you choose. "
        "Run with no command for an interactive session.",
    )
    sub = p.add_subparsers(dest="command")
    common = argparse.ArgumentParser(add_help=False)
    common.add_argument("--json", action="store_true", help="machine-readable output")
    common.add_argument("--stale-days", type=int, default=int(os.environ.get("STALE_DAYS", 90)))
    common.add_argument("--depth", type=int, default=int(os.environ.get("SEARCH_DEPTH", 5)))
    common.add_argument("--exclude-file", help="paths (one per line) that must never be listed or deleted")

    sub.add_parser("scan", parents=[common], help="list what can be freed, delete nothing")
    d = sub.add_parser("delete", parents=[common], help="delete items from the last scan")
    d.add_argument("--ids", help="finding ids, e.g. 1,3,5-7")
    d.add_argument("--all-safe", action="store_true", help="every finding without a warning")
    d.add_argument("--dry-run", action="store_true", help="show what would be deleted")
    d.add_argument("--allow-risky", action="store_true", help="also delete chosen items that carry warnings (only after the user confirmed them)")
    p.add_argument("--version", action="version", version=VERSION)
    a = p.parse_args()
    if getattr(a, "stale_days", 0) < 0 or getattr(a, "depth", 0) < 0:
        die(2, "--stale-days and --depth must not be negative")
    if a.command == "delete" and not a.ids and not a.all_safe:
        die(2, "delete needs --ids or --all-safe")
    ex = getattr(a, "exclude_file", None)
    if ex and not os.access(ex, os.R_OK):
        die(2, "cannot read %s" % ex)
    return a


def env_int(name, default):
    raw = os.environ.get(name)
    if raw is None:
        return default
    if not raw.isdigit():
        die(2, "%s must be a non-negative integer" % name)
    return int(raw)


def setup(a):
    if sys.version_info < (3, 9):
        die(2, "Python 3.9 or newer is required")
    if hasattr(os, "geteuid") and os.geteuid() == 0:
        die(2, "refusing to run as root")
    home = os.path.realpath(os.path.expanduser("~"))
    if not os.path.isdir(home) or os.path.dirname(home) == home:
        die(2, "cannot determine a usable home directory")
    C.home = Path(home)
    C.state = os.path.join(home, STATE_NAME)
    C.json = getattr(a, "json", False)
    C.apply = not getattr(a, "dry_run", False)
    C.stale_days = getattr(a, "stale_days", None) or env_int("STALE_DAYS", 90)
    C.depth = getattr(a, "depth", None) or env_int("SEARCH_DEPTH", 5)
    C.recent_days = env_int("RECENT_DAYS", 7)
    C.min_artifact_kb = env_int("MIN_ARTIFACT_KB", 20480)
    C.min_aged_kb = env_int("MIN_AGED_KB", 1024)
    C.aged_limit = env_int("AGED_LIMIT", 200)
    ex = getattr(a, "exclude_file", None)
    lines = read_lines(os.path.join(C.state, "exclude.txt")) + (read_lines(ex) if ex else [])
    C.exclude = {resolve_parent(l) for l in lines}
    C.repo_cache = {}
    C.allow_risky = getattr(a, "allow_risky", False)
    C.protected = protected_list()


def main():
    a = parse()
    setup(a)
    try:
        if a.command == "scan":
            items, unknown = scan_items()
            save_snapshot(items)
            if C.json:
                print(json.dumps({
                    "free_kb": free_kb(),
                    "findings": [i.as_dict() for i in items],
                    "unclassified": [{"path": i.path, "kb": i.kb} for i in unknown[:5]],
                }, indent=2))
            else:
                print_findings(items, unknown) if items else print("Nothing to clean.")
            return 0
        if a.command == "delete":
            snapshot = load_snapshot()
            chosen = parse_ids(a.ids or "", snapshot)
            if a.all_safe:
                chosen |= {i.id for i in snapshot if not i.risks}
            if not chosen:
                die(2, "no matching ids")
            acquire_lock()
            result = delete_items([i for i in snapshot if i.id in chosen])
            print_result(result)
            return 3 if result["failed"] else 0
        if sys.stdin.isatty() and not C.json:
            interactive_session()
        else:
            items, unknown = scan_items()
            save_snapshot(items)
            print_findings(items, unknown) if items else print("Nothing to clean.")
            print("To delete, run: cleanup.py delete --ids 1,3  (or --all-safe)")
    except KeyboardInterrupt:
        return 130
    return 0


if __name__ == "__main__":
    try:
        sys.stdout.reconfigure(errors="replace")
    except (AttributeError, ValueError):
        pass
    sys.exit(main())
