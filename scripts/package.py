#!/usr/bin/env python3
"""Builds a release archive that needs neither Node nor LuaJIT installed.

    python3 scripts/package.py [--os darwin|linux|win32] [--arch arm64|x64]
                               [--version V] [--out build/release] [--smoke]

The version is the one in companion/package.json. --version (CI passes the release
tag) only checks it: a tag that names another version stops the build.

The archive holds the two addon folders, ready to copy into Interface/AddOns,
and the helper with its own runtime: the official Node binary (downloaded from
nodejs.org and checked against the sha256 in scripts/runtime.json) and a LuaJIT
built from the pinned commit. The helper's code is the tracked tree at HEAD,
run by that Node exactly as from source; only companion/config.json differs
(per-user data folder, bundled LuaJIT). See docs/architecture.md, "Packaging".

--smoke starts the packaged helper with PATH stripped of node and luajit, loads
the page and runs one tool through the bundled LuaJIT. It needs the build's OS
to be this machine's.

Nothing is written outside --out and --work. Exit codes: 0 done, 1 failed.
"""
import argparse
import hashlib
import json
import os
import platform
import re
import shutil
import signal
import stat
import subprocess
import sys
import tarfile
import tempfile
import threading
import urllib.error
import urllib.request
import zipfile

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
PINS = os.path.join(ROOT, "scripts", "runtime.json")
NAME = "AzerothOracle"
# The helper's own tree: what `node app/companion/src/main.ts` and tools/lua/host.lua read at run time.
APP_PATHS = ["AzerothOracle", "AzerothOracle_Data", "companion/src", "companion/public", "companion/config.json",
             "companion/models.json", "companion/package.json", "tools/lua", "LICENSE"]
ADDON_PATHS = ["AzerothOracle", "AzerothOracle_Data"]
LAUNCHER = {"darwin": "Start Azeroth Oracle.command", "linux": "start-azeroth-oracle.sh",
            "win32": "Start Azeroth Oracle.cmd"}
MACOS_TARGET = "11.0"
# make variables of LuaJIT's Makefile that must not leak in from the environment (with every TARGET_* and HOST_*)
LUAJIT_MAKE_VARS = {"CC", "CROSS", "BUILDMODE", "XCFLAGS", "CCOPT", "CCDEBUG", "CCWARN", "CFLAGS", "LDFLAGS", "LIBS",
                    "STATIC_CC", "DYNAMIC_CC", "DEFAULT_CC", "MAKEFLAGS", "MFLAGS"}
# shipped at the top of the Windows archive under these names
WINDOWS_DOCS = {"docs/windows-first-install.md": "WINDOWS-FIRST-INSTALL.md", "docs/in-game-checklist.md": "IN-GAME-CHECKLIST.md"}


class PackageError(RuntimeError):
    pass


def log(message):
    print("package: " + message, flush=True)


def host_os():
    return {"Darwin": "darwin", "Linux": "linux", "Windows": "win32"}.get(platform.system(), platform.system().lower())


def host_arch():
    m = platform.machine().lower()
    return {"arm64": "arm64", "aarch64": "arm64", "x86_64": "x64", "amd64": "x64"}.get(m, m)


def run(cmd, cwd=None, env=None):
    proc = subprocess.run(cmd, cwd=cwd, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if proc.returncode != 0:
        tail = "\n".join(proc.stdout.splitlines()[-25:])
        raise PackageError("%s failed with exit %d:\n%s" % (" ".join(cmd[:3]), proc.returncode, tail))
    return proc.stdout


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def exe(target_os, name):
    return name + ".exe" if target_os == "win32" else name


def remove_tree(path):
    """shutil.rmtree that also removes read-only files (git's pack files on Windows)."""
    def retry(func, target, _exc):
        os.chmod(target, stat.S_IWRITE | stat.S_IREAD)
        func(target)
    shutil.rmtree(path, onerror=retry)


def make_executable(path):
    os.chmod(path, os.stat(path).st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)


# --- Node -------------------------------------------------------------------------------------------------------

def fetch_node(pins, target, work):
    """The official Node archive for `target`, verified. Returns its path."""
    entry = pins["node"]["files"].get(target)
    if not entry:
        raise PackageError("scripts/runtime.json pins no Node build for " + target)
    dest = os.path.join(work, "downloads", entry["file"])
    if not (os.path.exists(dest) and sha256_file(dest) == entry["sha256"]):
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        url = pins["node"]["base"] + entry["file"]
        log("downloading " + url)
        try:
            with urllib.request.urlopen(url, timeout=300) as resp, open(dest + ".part", "wb") as f:
                shutil.copyfileobj(resp, f)
        except (urllib.error.URLError, OSError) as e:
            raise PackageError("could not download %s: %s" % (url, e)) from None
        got = sha256_file(dest + ".part")
        if got != entry["sha256"]:
            os.remove(dest + ".part")
            raise PackageError("%s: sha256 %s does not match the pinned %s" % (entry["file"], got, entry["sha256"]))
        os.replace(dest + ".part", dest)
    return dest


def extract_node(archive, target_os, runtime_dir):
    """Copies the node binary and its licence out of the official archive."""
    want_bin = "node.exe" if target_os == "win32" else "bin/node"
    found = {}

    def keep(name, read):
        parts = name.split("/", 1)
        if len(parts) != 2:
            return
        if parts[1] == want_bin:
            found["bin"] = read()
        elif parts[1] == "LICENSE":
            found["licence"] = read()

    if archive.endswith(".zip"):
        with zipfile.ZipFile(archive) as z:
            for info in z.infolist():
                keep(info.filename, lambda info=info: z.read(info))
    else:
        with tarfile.open(archive) as t:
            for member in t:
                if member.isfile():
                    keep(member.name, lambda member=member: t.extractfile(member).read())
    if "bin" not in found or "licence" not in found:
        raise PackageError("the Node archive holds no %s or no LICENSE" % want_bin)
    node = os.path.join(runtime_dir, exe(target_os, "node"))
    with open(node, "wb") as f:
        f.write(found["bin"])
    make_executable(node)
    with open(os.path.join(runtime_dir, "NODE-LICENSE.txt"), "wb") as f:
        f.write(found["licence"])
    return node


# --- LuaJIT -----------------------------------------------------------------------------------------------------

def luajit_source(pins, work):
    """A checkout of the pinned LuaJIT commit (kept between runs)."""
    src = os.path.join(work, "luajit-src")
    commit = pins["luajit"]["commit"]
    if os.path.isdir(os.path.join(src, ".git")):
        head = subprocess.run(["git", "rev-parse", "HEAD"], cwd=src, capture_output=True, text=True).stdout.strip()
        if head == commit:
            return src
        remove_tree(src)
    os.makedirs(src)
    log("fetching LuaJIT " + commit[:12])
    run(["git", "init", "-q"], cwd=src)
    run(["git", "fetch", "-q", "--depth", "1", pins["luajit"]["repo"], commit], cwd=src)
    run(["git", "checkout", "-q", "FETCH_HEAD"], cwd=src)
    head = run(["git", "rev-parse", "HEAD"], cwd=src).strip()
    if head != commit:
        raise PackageError("LuaJIT checkout is %s, not the pinned %s" % (head, commit))
    return src


def build_luajit(pins, target_os, target_arch, work, runtime_dir):
    """Builds a self-contained luajit executable for the target and copies it with its copyright file."""
    if target_os != host_os():
        raise PackageError("LuaJIT for %s must be built on %s (this is %s)" % (target_os, target_os, host_os()))
    src = luajit_source(pins, work)
    build = os.path.join(work, "luajit-%s-%s" % (target_os, target_arch))
    stamp = os.path.join(build, ".built-" + pins["luajit"]["commit"])
    binary = os.path.join(build, "src", exe(target_os, "luajit"))
    if not (os.path.exists(stamp) and os.path.exists(binary)):
        if os.path.isdir(build):
            remove_tree(build)
        # a private copy per target, so two targets never share object files
        shutil.copytree(src, build, symlinks=True)
        # LuaJIT's Makefile takes its settings from make variables, and make reads the environment for them: a
        # TARGET_ARCH=x64 set by a CI job once ended up on the compiler's command line. Only what is passed below counts.
        env = {k: v for k, v in os.environ.items()
               if not k.startswith(("TARGET_", "HOST_")) and k not in LUAJIT_MAKE_VARS}
        make = ["make"]
        args = ["-C", "src", "BUILDMODE=static"]
        if target_os == "darwin":
            env["MACOSX_DEPLOYMENT_TARGET"] = MACOS_TARGET
            clang_arch = {"arm64": "arm64", "x64": "x86_64"}[target_arch]
            # host tools run on this machine; the interpreter itself is compiled for the target architecture
            args += ["HOST_CC=clang", "CC=clang -arch " + clang_arch]
        elif target_os == "linux":
            if target_arch != host_arch():
                raise PackageError("cross-building LuaJIT for linux-%s is not set up" % target_arch)
        elif target_os == "win32":
            if target_arch != host_arch():
                raise PackageError("cross-building LuaJIT for win32-%s is not set up" % target_arch)
            make = [shutil.which("mingw32-make") or shutil.which("make") or "mingw32-make"]
            # no MinGW runtime DLL may be needed next to luajit.exe
            args += ["CC=gcc", "TARGET_LDFLAGS=-static"]
        log("building LuaJIT for %s-%s" % (target_os, target_arch))
        run(make + args, cwd=build, env=env)
        if not os.path.exists(binary):
            raise PackageError("the LuaJIT build produced no " + os.path.basename(binary))
        open(stamp, "w").close()
    out = os.path.join(runtime_dir, exe(target_os, "luajit"))
    shutil.copy2(binary, out)
    make_executable(out)
    shutil.copy2(os.path.join(build, "COPYRIGHT"), os.path.join(runtime_dir, "LUAJIT-COPYRIGHT.txt"))
    return out


# --- the tree ---------------------------------------------------------------------------------------------------

def export_tracked(paths, dest):
    """The tracked content of `paths` at HEAD, never the working tree: a played-on checkout has answers in
    AzerothOracle/Inbox.lua and may have local edits."""
    os.makedirs(dest, exist_ok=True)
    # core.autocrlf off: a Windows checkout would otherwise export CRLF copies, and every system ships the same bytes
    archive = subprocess.run(["git", "-c", "core.autocrlf=false", "archive", "--format=tar", "HEAD", "--"] + paths,
                             cwd=ROOT, capture_output=True)
    if archive.returncode != 0:
        raise PackageError("git archive failed: " + archive.stderr.decode("utf-8", "replace").strip())
    with tempfile.TemporaryFile() as f:
        f.write(archive.stdout)
        f.seek(0)
        with tarfile.open(fileobj=f) as t:
            try:
                t.extractall(dest, filter="data")
            except TypeError:  # Python before 3.12
                t.extractall(dest)


def packaged_config(app_dir, target_os):
    path = os.path.join(app_dir, "companion", "config.json")
    with open(path, "r", encoding="utf-8") as f:
        cfg = json.load(f)
    cfg["dataDir"] = "@user"
    cfg["luajit"] = "../../runtime/" + exe(target_os, "luajit")
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        json.dump(cfg, f, indent=2)
        f.write("\n")


def write_launcher(helper_dir, target_os):
    path = os.path.join(helper_dir, LAUNCHER[target_os])
    if target_os == "win32":
        text = "\r\n".join([
            "@echo off",
            "rem Starts the Azeroth Oracle helper and opens its page. Close this window to stop it.",
            'pushd "%~dp0"',
            '"runtime\\node.exe" "app\\companion\\src\\main.ts" --open %*',
            "if errorlevel 1 pause",
            "",
        ])
    else:
        lines = [
            "#!/bin/sh",
            "# Starts the Azeroth Oracle helper and opens its page. Press Ctrl+C or close this window to stop it.",
            'cd "$(dirname "$0")" || exit 1',
        ]
        if target_os == "darwin":
            # A downloaded copy is quarantined, and macOS then stops the bundled LuaJIT (which no Apple developer
            # account has signed) behind a dialog. Say what to do rather than hang; the user runs the command.
            lines += [
                "if xattr -p com.apple.quarantine runtime/luajit >/dev/null 2>&1; then",
                '  echo "macOS has not been told to trust this download yet."',
                '  echo "Run this once in Terminal, then start the helper again:"',
                '  echo',
                '  echo "  xattr -dr com.apple.quarantine \\"$(pwd)\\""',
                '  echo',
                "  exit 1",
                "fi",
            ]
        lines += ['exec ./runtime/node app/companion/src/main.ts --open "$@"', ""]
        text = "\n".join(lines)
    with open(path, "w", encoding="utf-8", newline="") as f:
        f.write(text)
    if target_os != "win32":
        make_executable(path)
    return path


def install_text(target_os, version, node_version):
    launcher = LAUNCHER[target_os]
    lines = [
        "Azeroth Oracle %s" % version,
        "",
        "An assistant for World of Warcraft: Forever. This folder has two parts.",
        "",
        "1. The addon",
        "",
        "   Copy the two folders inside AddOns (AzerothOracle and AzerothOracle_Data) into",
        "",
        "       <World of Warcraft>/_forever_/Interface/AddOns/",
        "",
        "   Restart the game. A book icon appears at the minimap; click it to open",
        "   the window. The addon answers many questions on its own.",
        "",
        "2. The helper",
        "",
        "   The helper sends the questions the addon cannot answer to a language model",
        "   through your own OpenRouter account. It needs nothing installed.",
        "",
    ]
    if target_os == "darwin":
        lines += [
            "   macOS does not know this download, so tell it once that you trust it.",
            "   Open Terminal, type the line below with a space at the end, drag the",
            "   Helper folder onto the window and press Return:",
            "",
            "       xattr -dr com.apple.quarantine ",
            "",
            '   Then double-click "%s" in the Helper folder.' % launcher,
            "   A Terminal window opens and your browser shows the helper's page.",
        ]
    elif target_os == "win32":
        lines += [
            '   Double-click "%s" in the Helper folder. If Windows shows' % launcher,
            '   "Windows protected your PC", choose More info, then Run anyway.',
            "   A window opens and your browser shows the helper's page.",
            "   WINDOWS-FIRST-INSTALL.md lists what to check when a step fails.",
        ]
    else:
        lines += [
            "   Run ./%s in the Helper folder." % launcher,
            "   Your browser shows the helper's page. It needs glibc 2.35 or newer.",
        ]
    lines += [
        "",
        "   On the page: paste your OpenRouter key (https://openrouter.ai/keys), pick a",
        "   model, pick your game folder and set a monthly cap. The page is served on",
        "   your own machine only, at http://127.0.0.1:4747.",
        "",
        "   Keep the Helper folder where you like, but keep its contents together.",
        "   To stop the helper, close its window.",
        "",
        "Where things are kept",
        "",
        "   Your key and settings:  " + {
            "darwin": "~/.config/azeroth-oracle/config.json",
            "linux": "~/.config/azeroth-oracle/config.json",
            "win32": "%APPDATA%\\azeroth-oracle\\config.json",
        }[target_os],
        "   Request log and spend:  " + {
            "darwin": "~/Library/Application Support/azeroth-oracle/",
            "linux": "~/.local/state/azeroth-oracle/",
            "win32": "%LOCALAPPDATA%\\azeroth-oracle\\",
        }[target_os],
        "",
        "   The key is never written into the game folder or this folder. To remove it,",
        "   click Remove key on the page or delete the config file.",
        "",
        "README.md explains what the addon can answer, what leaves your computer and",
        "where the game data comes from.",
        "",
        "Licences: Azeroth Oracle is GPLv3 (LICENSE). The bundled game data carries its",
        "own notices in AddOns/AzerothOracle_Data. The helper runs on Node.js %s" % node_version,
        "(Helper/runtime/NODE-LICENSE.txt) and LuaJIT (Helper/runtime/LUAJIT-COPYRIGHT.txt).",
        "",
        "World of Warcraft is a trademark of Blizzard Entertainment. This project is not",
        "affiliated with Blizzard.",
        "",
    ]
    return ("\r\n" if target_os == "win32" else "\n").join(lines)


def assemble(pins, target_os, target_arch, version, work):
    name = "%s-%s-%s-%s" % (NAME, version, target_os, target_arch)
    stage = os.path.join(work, "stage")
    top = os.path.join(stage, name)
    if os.path.isdir(top):
        shutil.rmtree(top)
    helper = os.path.join(top, "Helper")
    runtime = os.path.join(helper, "runtime")
    app = os.path.join(helper, "app")
    os.makedirs(runtime)

    dirty = subprocess.run(["git", "status", "--porcelain", "--"] + APP_PATHS, cwd=ROOT, capture_output=True, text=True)
    if dirty.stdout.strip():
        log("note: uncommitted changes are not packaged; the archive holds HEAD")
    export_tracked(ADDON_PATHS, os.path.join(top, "AddOns"))
    export_tracked(APP_PATHS, app)
    export_tracked(["LICENSE", "README.md"], top)
    if target_os == "win32":
        # the first-install and troubleshooting guide and the in-game checklist travel with the Windows archive
        guide = os.path.join(work, "guide")
        export_tracked(sorted(WINDOWS_DOCS), guide)
        for source, shipped in WINDOWS_DOCS.items():
            shutil.copy2(os.path.join(guide, *source.split("/")), os.path.join(top, shipped))
    packaged_config(app, target_os)

    extract_node(fetch_node(pins, "%s-%s" % (target_os, target_arch), work), target_os, runtime)
    build_luajit(pins, target_os, target_arch, work, runtime)
    write_launcher(helper, target_os)
    with open(os.path.join(top, "INSTALL.txt"), "w", encoding="utf-8", newline="") as f:
        f.write(install_text(target_os, version, pins["node"]["version"]))
    return stage, name


def make_archive(stage, name, target_os, out_dir):
    os.makedirs(out_dir, exist_ok=True)
    top = os.path.join(stage, name)
    if target_os == "win32":
        path = os.path.join(out_dir, name + ".zip")
        with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
            for base, dirs, files in os.walk(top):
                dirs.sort()
                for fn in sorted(files):
                    full = os.path.join(base, fn)
                    z.write(full, os.path.relpath(full, stage).replace(os.sep, "/"))
    else:
        path = os.path.join(out_dir, name + ".tar.gz")

        def clean(info):
            info.uid = info.gid = 0
            info.uname = info.gname = ""
            return info

        with tarfile.open(path, "w:gz") as t:
            t.add(top, arcname=name, filter=clean)
    return path


# --- smoke test -------------------------------------------------------------------------------------------------

def listing(root):
    """Every directory and file under root with what would change if it were written: size and modification time."""
    out = {}
    for base, dirs, files in os.walk(root):
        for d in dirs:
            out[os.path.relpath(os.path.join(base, d), root) + os.sep] = None
        for fn in files:
            full = os.path.join(base, fn)
            st = os.stat(full)
            out[os.path.relpath(full, root)] = (st.st_size, st.st_mtime_ns)
    return out


def http(method, url, token=None, body=None):
    headers = {}
    data = None
    if token:
        headers["X-Oracle-Token"] = token
    if body is not None:
        data = json.dumps(body).encode()
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=60) as resp:
            return resp.status, resp.read().decode("utf-8")
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode("utf-8", "replace")


def smoke(stage, name, target_os):
    """Starts the packaged helper as a player would, without node or luajit on PATH, and uses it."""
    if target_os != host_os():
        raise PackageError("--smoke needs a %s machine (this is %s)" % (target_os, host_os()))
    helper = os.path.join(stage, name, "Helper")
    home = tempfile.mkdtemp(prefix="oracle-smoke-")
    if target_os == "win32":
        system_root = os.environ.get("SystemRoot", r"C:\Windows")
        env = {"SystemRoot": system_root, "PATH": os.path.join(system_root, "System32"), "USERPROFILE": home,
               "APPDATA": os.path.join(home, "AppData", "Roaming"), "LOCALAPPDATA": os.path.join(home, "AppData", "Local"),
               "TEMP": home, "TMP": home}
    else:
        env = {"PATH": "/usr/bin:/bin", "HOME": home, "TMPDIR": home}
    for tool in ("node", "luajit"):
        if shutil.which(tool, path=env["PATH"]):
            raise PackageError("the stripped PATH still finds %s; the smoke test would prove nothing" % tool)
    # no key, a free port, and a listing URL that answers at once with "connection refused": nothing leaves the machine
    env.update({"ORACLE_PORT": "0", "ORACLE_BASE_URL": "http://127.0.0.1:9/api/v1"})
    before = listing(helper)
    node = os.path.join(helper, "runtime", exe(target_os, "node"))
    main = os.path.join("app", "companion", "src", "main.ts")
    proc = subprocess.Popen([node, main], cwd=helper, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    lines = []
    ready = threading.Event()

    def pump():
        for line in proc.stdout:
            lines.append(line.rstrip("\n"))
            if "http://127.0.0.1:" in line:
                ready.set()
        ready.set()

    threading.Thread(target=pump, daemon=True).start()
    try:
        if not ready.wait(60) or proc.poll() is not None:
            raise PackageError("the packaged helper did not start:\n" + "\n".join(lines[-20:]))
        m = re.search(r"http://127\.0\.0\.1:(\d+)", "\n".join(lines))
        if not m:
            raise PackageError("the packaged helper printed no address:\n" + "\n".join(lines[-20:]))
        base = "http://127.0.0.1:" + m.group(1)

        status, page = http("GET", base + "/")
        token = re.search(r'name="oracle-token" content="([0-9a-f]+)"', page)
        if status != 200 or not token:
            raise PackageError("GET / gave %d and no token" % status)
        log("smoke: the setup page loads on " + base)

        status, text = http("POST", base + "/api/tool", token.group(1),
                            {"name": "lookup", "args": {"query": "copper chain belt", "kind": "recipe"}})
        if status != 200:
            raise PackageError("a lookup through the bundled LuaJIT gave %d: %s" % (status, text[:300]))
        card = json.loads(text).get("card") or {}
        flat = json.dumps(card)
        if card.get("kind") in (None, "error") or "Copper Bar" not in flat:
            raise PackageError("the lookup card is not the recipe: " + flat[:300])
        log("smoke: a recipe lookup ran through the bundled LuaJIT (card kind %s)" % card.get("kind"))

        status, text = http("POST", base + "/api/tool", token.group(1),
                            {"name": "profession_plan", "args": {"profession": "Blacksmithing", "from": 1, "target": 75}})
        kind = (json.loads(text).get("card") or {}).get("kind") if status == 200 else None
        if kind in (None, "error"):
            raise PackageError("a profession plan through the bundled LuaJIT gave %d: %s" % (status, text[:300]))
        log("smoke: a profession plan ran through the bundled LuaJIT (card kind %s)" % kind)
    finally:
        if proc.poll() is None:
            if target_os == "win32":
                proc.terminate()
            else:
                proc.send_signal(signal.SIGTERM)
            try:
                proc.wait(20)
            except subprocess.TimeoutExpired:
                proc.kill()
    after = listing(helper)
    touched = sorted(k for k in set(before) | set(after) if before.get(k, "absent") != after.get(k, "absent"))
    if touched:
        raise PackageError("the helper changed its own folder: " + ", ".join(touched[:10]))
    written = sorted(k for k, v in listing(home).items() if v is not None)
    shutil.rmtree(home, ignore_errors=True)
    log("smoke: nothing was written into the Helper folder; the per-user folders got %d file(s)" % len(written))
    for rel in written:
        log("smoke:   " + rel)


def release_version(given):
    """The version the archive is named after: the one in companion/package.json. A version given on the command
    line (CI passes the release tag) must be that same version, so a tag never ships files that name another."""
    with open(os.path.join(ROOT, "companion", "package.json"), "r", encoding="utf-8") as f:
        version = json.load(f)["version"]
    if given and given != version:
        raise PackageError("asked to package version %s, but companion/package.json says %s: raise the version "
                           "in the files first (the README lists them)" % (given, version))
    return version


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    p.add_argument("--os", dest="target_os", default=host_os(), choices=sorted(LAUNCHER))
    p.add_argument("--arch", default=host_arch(), choices=["arm64", "x64"])
    p.add_argument("--version")
    p.add_argument("--out", default=os.path.join(ROOT, "build", "release"))
    p.add_argument("--work", default=os.path.join(ROOT, "build", "package"))
    p.add_argument("--smoke", action="store_true")
    a = p.parse_args(argv)
    try:
        with open(PINS, "r", encoding="utf-8") as f:
            pins = json.load(f)
        version = release_version(a.version)
        if not re.fullmatch(r"[0-9A-Za-z][0-9A-Za-z.+-]{0,40}", version):
            raise PackageError("the version %r is not usable in a file name" % version)
        work = os.path.join(os.path.abspath(a.work), "%s-%s" % (a.target_os, a.arch))
        os.makedirs(work, exist_ok=True)
        stage, name = assemble(pins, a.target_os, a.arch, version, work)
        if a.smoke:
            smoke(stage, name, a.target_os)
        archive = make_archive(stage, name, a.target_os, os.path.abspath(a.out))
        size = os.path.getsize(archive)
        log("%s  %.1f MB  sha256 %s" % (os.path.relpath(archive, ROOT), size / 1e6, sha256_file(archive)))
        return 0
    except PackageError as e:
        print("package: FAILED: " + str(e), file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
