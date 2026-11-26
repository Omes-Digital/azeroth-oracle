"""Cached client tables from wago.tools (CSV only, the documented route, one request at a time)."""
import csv
import hashlib
import io
import os
import time
import urllib.error
import urllib.request

ROUTE = "https://wago.tools/db2/{table}/csv?version={version}"
USER_AGENT = "azeroth-oracle-bake/0.1 (CSV downloads only)"
PAUSE_SECONDS = 1.0

csv.field_size_limit(1 << 24)


class FetchError(RuntimeError):
    pass


class Cache:
    def __init__(self, root, version):
        self.dir = os.path.join(root, version)
        self.version = version
        self._rows = {}
        self._sha = {}
        self._last_fetch = 0.0

    def path(self, table):
        return os.path.join(self.dir, table + ".csv")

    def _fetch(self, table):
        wait = PAUSE_SECONDS - (time.time() - self._last_fetch)
        if wait > 0:
            time.sleep(wait)
        url = ROUTE.format(table=table, version=self.version)
        req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
        try:
            with urllib.request.urlopen(req, timeout=120) as resp:
                ctype = resp.headers.get("Content-Type", "")
                body = resp.read()
        except urllib.error.HTTPError as e:
            raise FetchError("%s: HTTP %d %s" % (table, e.code, e.read()[:120])) from None
        finally:
            self._last_fetch = time.time()
        if "csv" not in ctype.lower() or body.lstrip()[:1] in (b"{", b"<"):
            raise FetchError("%s: not a CSV response (%s)" % (table, ctype))
        os.makedirs(self.dir, exist_ok=True)
        tmp = self.path(table) + ".part"
        with open(tmp, "wb") as f:
            f.write(body)
        os.replace(tmp, self.path(table))

    def rows(self, table):
        if table not in self._rows:
            if not os.path.exists(self.path(table)):
                self._fetch(table)
            with open(self.path(table), "rb") as f:
                raw = f.read()
            self._sha[table] = hashlib.sha256(raw).hexdigest()
            text = raw.decode("utf-8")
            if text.startswith("﻿"):
                text = text[1:]
            reader = csv.DictReader(io.StringIO(text, newline=""))
            self._rows[table] = list(reader)
        return self._rows[table]

    def sha256(self, table):
        self.rows(table)
        return self._sha[table]

    def row_count(self, table):
        return len(self.rows(table))
