#!/usr/bin/env python3
"""Fills .cache/ with the pinned sources the acceptance checks read.

    python3 scripts/fetch_cache.py

A developer's .cache/ already holds these from the bake and the research, and
then this does nothing. A fresh checkout (CI) gets:

- the client tables named in AzerothOracle_Data/manifest.json, from wago.tools
  by its CSV route, one request a second, each checked against the manifest's
  sha256 (check 3 and the Python tests);
- ForeverDB and What's Training at the commits the manifest names (the same);
- Blizzard's interface source at the commit named in tools/luacheck/forever_globals.lua
  (one Lua spec of check 2);
- OpenRouter's public model listing (one helper test of check 6).

Everything fetched is public and needs no key. Exit 0 done, 1 failed.
"""
import hashlib
import json
import os
import re
import subprocess
import sys
import time
import urllib.error
import urllib.request

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
sys.path.insert(0, ROOT)
from tools.bake import wagocache  # noqa: E402  (the one place the wago route and its pace are defined)

CACHE = os.path.join(ROOT, ".cache")
UI_SOURCE_REPO = "https://github.com/Gethe/wow-ui-source"
GLOBALS = os.path.join(ROOT, "tools", "luacheck", "forever_globals.lua")
FOREVERDB = "https://github.com/foreverfraddons/forever-db.git"
WHATSTRAINING = "https://github.com/fusionpit/WhatsTraining"
MODELS_URL = "https://openrouter.ai/api/v1/models"


class FetchFailed(RuntimeError):
    pass


def log(message):
    print("fetch_cache: " + message, flush=True)


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def git(args, cwd):
    proc = subprocess.run(["git"] + args, cwd=cwd, capture_output=True, text=True)
    if proc.returncode != 0:
        raise FetchFailed("git %s failed: %s" % (" ".join(args[:2]), proc.stderr.strip()[-300:]))
    return proc.stdout.strip()


def git_source(dest, repo, commit):
    """`dest` checked out at exactly `commit`. An existing checkout at that commit is left alone."""
    if os.path.exists(os.path.join(dest, ".git")):  # a directory, or a file in a linked worktree
        if git(["rev-parse", "HEAD"], dest) == commit:
            return False
        raise FetchFailed("%s is at another commit than the pinned %s; remove it or check it out yourself"
                          % (os.path.relpath(dest, ROOT), commit[:12]))
    if os.path.exists(dest) and os.listdir(dest):
        raise FetchFailed("%s exists and is not a git checkout" % os.path.relpath(dest, ROOT))
    os.makedirs(dest, exist_ok=True)
    log("fetching %s at %s" % (repo, commit[:12]))
    git(["init", "-q"], dest)
    # the bake records a checksum of each source file's bytes; Git for Windows would otherwise check
    # them out with CRLF line endings, and a bake from that checkout fails the reconcile check elsewhere
    git(["config", "core.autocrlf", "false"], dest)
    git(["fetch", "-q", "--depth", "1", repo, commit], dest)
    git(["checkout", "-q", "FETCH_HEAD"], dest)
    if git(["rev-parse", "HEAD"], dest) != commit:
        raise FetchFailed("%s did not end up at %s" % (repo, commit))
    return True


def ui_source_commit():
    """The commit of Blizzard's interface source the committed list of client functions was generated from: its
    header names it, so the API manifest test always reads the tree that list came from."""
    with open(GLOBALS, "r", encoding="utf-8") as f:
        head = f.read(2000)
    m = re.search(r"^-- Ref\s*:\s*([0-9a-f]{40})\s*$", head, re.M)
    if not m:
        raise FetchFailed("tools/luacheck/forever_globals.lua names no source commit in its header")
    return m.group(1)


def wago_tables(manifest):
    version = manifest["build"]
    cache = wagocache.Cache(os.path.join(CACHE, "wago"), version)
    fetched = 0
    for table in sorted(manifest["tables"]):
        want = manifest["tables"][table]["sha256"]
        path = cache.path(table)
        if os.path.exists(path) and sha256_file(path) == want:
            continue
        if os.path.exists(path):
            raise FetchFailed("cached %s.csv does not match the manifest; remove it to fetch it again" % table)
        try:
            cache._fetch(table)
        except wagocache.FetchError as e:
            raise FetchFailed("wago.tools: %s" % e) from None
        fetched += 1
        if sha256_file(path) != want:
            os.remove(path)
            raise FetchFailed("%s.csv from wago.tools does not match the sha256 in the manifest: the tables for "
                              "build %s are no longer served as baked" % (table, version))
    return fetched


def models_listing():
    dest = os.path.join(CACHE, "openrouter", "models.json")
    if os.path.exists(dest):
        return False
    os.makedirs(os.path.dirname(dest), exist_ok=True)
    log("fetching " + MODELS_URL)
    last = None
    for attempt in range(3):
        try:
            req = urllib.request.Request(MODELS_URL, headers={"User-Agent": "azeroth-oracle-checks/0.1"})
            with urllib.request.urlopen(req, timeout=60) as resp:
                body = resp.read()
            json.loads(body)["data"]
            with open(dest + ".part", "wb") as f:
                f.write(body)
            os.replace(dest + ".part", dest)
            return True
        except (urllib.error.URLError, OSError, ValueError, KeyError) as e:
            last = e
            time.sleep(2 * (attempt + 1))
    raise FetchFailed("could not read %s: %s" % (MODELS_URL, last))


def main():
    try:
        with open(os.path.join(ROOT, "AzerothOracle_Data", "manifest.json"), "r", encoding="utf-8") as f:
            manifest = json.load(f)
        n = wago_tables(manifest)
        log("client tables for %s: %d fetched, %d in the manifest" % (manifest["build"], n, len(manifest["tables"])))
        done = []
        if git_source(os.path.join(CACHE, "questdata", "foreverdb"), FOREVERDB, manifest["foreverdb"]["commit"]):
            done.append("ForeverDB")
        if git_source(os.path.join(CACHE, "addons", "WhatsTraining"), WHATSTRAINING, manifest["whatstraining"]["commit"]):
            done.append("What's Training")
        if git_source(os.path.join(CACHE, "wow-ui-source"), UI_SOURCE_REPO, ui_source_commit()):
            done.append("interface source")
        if models_listing():
            done.append("model listing")
        log("fetched: " + (", ".join(done) if done else "nothing, the cache was complete"))
        return 0
    except FetchFailed as e:
        print("fetch_cache: FAILED: " + str(e), file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
