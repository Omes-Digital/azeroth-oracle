import json
import os
import shutil
import subprocess
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
if ROOT not in sys.path:
    sys.path.insert(0, ROOT)

DATA = os.path.join(ROOT, "AzerothOracle_Data")
CACHE = os.path.join(ROOT, ".cache", "wago")
WT_CACHE = os.path.join(ROOT, ".cache", "addons", "WhatsTraining")
FDB_CACHE = os.path.join(ROOT, ".cache", "questdata", "foreverdb")
WT_FIXTURE = os.path.join(ROOT, "tests", "fixtures", "data", "whatstraining")
with open(os.path.join(DATA, "manifest.json"), "r", encoding="utf-8") as _f:
    VERSION = json.load(_f)["build"]  # the build the committed data was baked from, e.g. "1.60.1.71037"
BUILD_NUMBER = int(VERSION.rsplit(".", 1)[1])
LUAJIT = shutil.which("luajit")


def have_cache():
    return (os.path.isdir(os.path.join(CACHE, VERSION)) and os.path.isdir(WT_CACHE)
            and os.path.isdir(FDB_CACHE))


def copy_data(dest):
    """A scratch copy of the committed data folder."""
    shutil.copytree(DATA, dest)
    return dest


def luajit_run(*args):
    return subprocess.run([LUAJIT, os.path.join(ROOT, "tests", "python", "load_data.lua"), *args],
                          capture_output=True, text=True, cwd=ROOT)


def read_text(path):
    with open(path, "r", encoding="utf-8") as f:
        return f.read()


def write_text(path, text):
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)


class quiet:
    """Silence stdout and stderr of a noisy call."""

    def __enter__(self):
        import contextlib
        import io
        self._stack = contextlib.ExitStack()
        self._stack.enter_context(contextlib.redirect_stdout(io.StringIO()))
        self._stack.enter_context(contextlib.redirect_stderr(io.StringIO()))
        return self

    def __exit__(self, *exc):
        self._stack.close()
        return False
