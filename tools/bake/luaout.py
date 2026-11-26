"""Deterministic Lua writer: one record per line inside size-limited chunks (contract 7.2)."""
import math
import re

MAX_RECORDS = 1000
MAX_CONSTANTS = 16000

_IDENT = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")
_RESERVED = frozenset("""and break do else elseif end false for function goto if in local nil not or repeat
return then true until while""".split())
_ESC = {"\\": "\\\\", '"': '\\"', "\n": "\\n", "\r": "\\r", "\t": "\\t"}


def lua_string(s):
    out = ['"']
    for ch in s:
        if ch in _ESC:
            out.append(_ESC[ch])
        elif ord(ch) < 32 or ord(ch) == 127:
            out.append("\\%03d" % ord(ch))
        else:
            out.append(ch)
    out.append('"')
    return "".join(out)


def lua_number(x):
    if isinstance(x, bool):
        raise TypeError("bool is not a number")
    if isinstance(x, int):
        return str(x)
    if math.isnan(x) or math.isinf(x):
        raise ValueError("non-finite number")
    r = round(x, 4)
    if r == int(r) and abs(r) < 2 ** 53:
        return str(int(r))
    s = repr(r)
    if "e" in s or "E" in s:
        s = ("%.4f" % r).rstrip("0").rstrip(".")
    return s


def lua_key(k):
    if isinstance(k, int) and not isinstance(k, bool):
        return "[%d]" % k
    if isinstance(k, str):
        if _IDENT.match(k) and k not in _RESERVED:
            return k
        return "[%s]" % lua_string(k)
    raise TypeError("unsupported key %r" % (k,))


class Mixed:
    """A Lua table with positional entries followed by named fields: {1,2,fac="Horde"}."""

    def __init__(self, items, named):
        self.items = list(items)
        self.named = dict(named)


def lua_value(v):
    """dict -> keyed table (insertion order), list/tuple -> array table."""
    if v is True:
        return "true"
    if v is False:
        return "false"
    if v is None:
        return "nil"
    if isinstance(v, str):
        return lua_string(v)
    if isinstance(v, (int, float)):
        return lua_number(v)
    if isinstance(v, Mixed):
        return "{" + ",".join([lua_value(x) for x in v.items]
                              + ["%s=%s" % (lua_key(k), lua_value(x)) for k, x in v.named.items()]) + "}"
    if isinstance(v, dict):
        return "{" + ",".join("%s=%s" % (lua_key(k), lua_value(x)) for k, x in v.items()) + "}"
    if isinstance(v, (list, tuple)):
        return "{" + ",".join(lua_value(x) for x in v) + "}"
    raise TypeError("cannot emit %r" % (v,))


def constants(v, acc):
    """Collect the distinct constants (strings and numbers) a record adds to its function."""
    if isinstance(v, bool) or v is None:
        return
    if isinstance(v, str):
        acc.add(("s", v))
    elif isinstance(v, (int, float)):
        acc.add(("n", float(round(v, 4)) if isinstance(v, float) else v))
    elif isinstance(v, Mixed):
        for x in v.items:
            constants(x, acc)
        for k, x in v.named.items():
            constants(k, acc)
            constants(x, acc)
    elif isinstance(v, dict):
        for k, x in v.items():
            constants(k, acc)
            constants(x, acc)
    elif isinstance(v, (list, tuple)):
        for x in v:
            constants(x, acc)


def chunked(target, records):
    """records: iterable of (key, value) in the order to write. Returns Lua text (list of lines)."""
    lines = []
    consts = set()
    count = 0
    open_chunk = False
    for key, value in records:
        add = set()
        constants(key, add)
        constants(value, add)
        if open_chunk and (count >= MAX_RECORDS or len(consts | add) > MAX_CONSTANTS):
            lines.append("end)(%s)" % target)
            open_chunk = False
        if not open_chunk:
            lines.append(";(function(t)")
            open_chunk = True
            consts = set()
            count = 0
        consts |= add
        count += 1
        lines.append("t[%s]=%s" % (lua_number(key) if not isinstance(key, str) else lua_string(key),
                                   lua_value(value)))
    if open_chunk:
        lines.append("end)(%s)" % target)
    return lines
