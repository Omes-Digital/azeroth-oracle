"""Tokenizer and parser for the Lua table-constructor subset the bake inputs use.

Parse, never execute (contract 7.3). Supported: tables with `name = v`, `[k] = v` and
positional values, integers and floats, double- and single-quoted strings, long strings,
`true`, `false`, `nil`, trailing commas, `--` comments. Any other expression, such as
`ns.L.FACTION_2586` or `5 * 60`, becomes an `Opaque` token holding its source text and is
never evaluated.
"""
import re

__all__ = ["LuaError", "Opaque", "LuaTable", "parse_value", "parse_table_assignment",
           "parse_record_line", "unquote"]


class LuaError(ValueError):
    pass


class Opaque:
    """An expression the parser does not evaluate."""
    __slots__ = ("text",)

    def __init__(self, text):
        self.text = text

    def __eq__(self, other):
        return isinstance(other, Opaque) and other.text == self.text

    def __hash__(self):
        return hash(("opaque", self.text))

    def __repr__(self):
        return "Opaque(%r)" % self.text


class LuaTable:
    """`array` holds positional values (None for `nil`); `hash` holds keyed values."""
    __slots__ = ("array", "hash")

    def __init__(self):
        self.array = []
        self.hash = {}

    def get(self, key, default=None):
        """Lookup by Lua key: positive ints address the array part first (1-based)."""
        if isinstance(key, int) and not isinstance(key, bool) and 1 <= key <= len(self.array):
            v = self.array[key - 1]
            if v is not None:
                return v
        return self.hash.get(key, default)

    def __repr__(self):
        return "LuaTable(%r, %r)" % (self.array, self.hash)


_TOKEN = re.compile(r"""
  (?P<ws>\s+)
 |(?P<lcomment>--\[(?P<ceq>=*)\[.*?\](?P=ceq)\])
 |(?P<comment>--[^\n]*)
 |(?P<num>0[xX][0-9a-fA-F]+|(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?)
 |(?P<str>"(?:[^"\\\n]|\\.|\\\n)*"|'(?:[^'\\\n]|\\.|\\\n)*')
 |(?P<lstr>\[(?P<seq>=*)\[.*?\](?P=seq)\])
 |(?P<name>[A-Za-z_][A-Za-z_0-9]*)
 |(?P<op>\.\.\.|\.\.|==|~=|<=|>=|[{}\[\]()=,;.:+\-*/%^\#<>])
""", re.X | re.S)

_ESC = {"n": "\n", "t": "\t", "r": "\r", "a": "\a", "b": "\b", "f": "\f", "v": "\v",
        "\\": "\\", '"': '"', "'": "'", "\n": "\n"}


def unquote(tok):
    body = tok[1:-1]
    if "\\" not in body:
        return body
    out = []
    i = 0
    n = len(body)
    while i < n:
        c = body[i]
        if c != "\\":
            out.append(c)
            i += 1
            continue
        i += 1
        if i >= n:
            raise LuaError("dangling backslash in string")
        c = body[i]
        if c in _ESC:
            out.append(_ESC[c])
            i += 1
        elif c.isdigit():
            j = i
            while j < n and j < i + 3 and body[j].isdigit():
                j += 1
            out.append(chr(int(body[i:j])))
            i = j
        elif c == "x":
            out.append(chr(int(body[i + 1:i + 3], 16)))
            i += 3
        else:
            raise LuaError("unsupported escape \\%s" % c)
    return "".join(out)


def _tokens(text, pos=0):
    """Yield (kind, value, start, end) skipping whitespace and comments."""
    n = len(text)
    match = _TOKEN.match
    while pos < n:
        m = match(text, pos)
        if m is None:
            raise LuaError("cannot tokenize at offset %d: %r" % (pos, text[pos:pos + 30]))
        kind = m.lastgroup
        end = m.end()
        if kind in ("ws", "lcomment", "comment", "ceq"):
            pos = end
            continue
        # lastgroup can be an inner group name for long strings
        if kind == "seq":
            kind = "lstr"
        yield kind, m.group(0), m.start(), end
        pos = end


class _Parser:
    def __init__(self, text, pos=0):
        self.text = text
        self.it = _tokens(text, pos)
        self.buf = []

    def peek(self):
        if not self.buf:
            try:
                self.buf.append(next(self.it))
            except StopIteration:
                return None
        return self.buf[0]

    def next(self):
        t = self.peek()
        if t is not None:
            self.buf.pop(0)
        return t

    def peek2(self):
        self.peek()
        if len(self.buf) < 2:
            try:
                self.buf.append(next(self.it))
            except StopIteration:
                return None
        return self.buf[1] if len(self.buf) > 1 else None

    def opaque(self, first):
        """Collect an expression from `first` (already consumed) to a depth-0 terminator."""
        start = first[2]
        end = first[3]
        depth = 1 if first[1] in ("(", "[", "{") else 0
        while True:
            t = self.peek()
            if t is None:
                break
            v = t[1]
            if depth == 0 and t[0] == "op" and v in (",", ";", "}"):
                break
            if t[0] == "op":
                if v in ("(", "[", "{"):
                    depth += 1
                elif v in (")", "]", "}"):
                    depth -= 1
                    if depth < 0:
                        break
            self.next()
            end = t[3]
        return Opaque(self.text[start:end])

    def value(self):
        t = self.next()
        if t is None:
            raise LuaError("unexpected end of input")
        kind, v = t[0], t[1]
        if kind == "op" and v == "{":
            return self.table()
        if kind == "op" and v in ("-", "+"):
            n = self.peek()
            if n is not None and n[0] == "num":
                self.next()
                val = _number(n[1])
                if not self._at_end_of_expr():
                    return self.opaque_from(t, n)
                return -val if v == "-" else val
            return self.opaque(t)
        if kind == "num":
            val = _number(v)
            if not self._at_end_of_expr():
                return self.opaque(t)
            return val
        if kind == "str":
            s = unquote(v)
            if not self._at_end_of_expr():
                return self.opaque(t)
            return s
        if kind == "lstr":
            s = re.sub(r"^\[=*\[\n?", "", v)
            s = re.sub(r"\]=*\]$", "", s)
            if not self._at_end_of_expr():
                return self.opaque(t)
            return s
        if kind == "name":
            if v in ("true", "false", "nil") and self._at_end_of_expr():
                return {"true": True, "false": False, "nil": None}[v]
            return self.opaque(t)
        return self.opaque(t)

    def opaque_from(self, first, second):
        o = self.opaque(second)
        return Opaque(self.text[first[2]:second[2]] + o.text)

    def _at_end_of_expr(self):
        t = self.peek()
        return t is None or (t[0] == "op" and t[1] in (",", ";", "}"))

    def table(self):
        tab = LuaTable()
        while True:
            t = self.peek()
            if t is None:
                raise LuaError("unterminated table")
            if t[0] == "op" and t[1] == "}":
                self.next()
                return tab
            if t[0] == "op" and t[1] == "[":
                n2 = self.peek2()
                if n2 is not None and not (n2[0] == "op" and n2[1] == "["):
                    self.next()
                    key = self.value_until("]")
                    close = self.next()
                    if close is None or close[1] != "]":
                        raise LuaError("expected ] after key")
                    eq = self.next()
                    if eq is None or eq[1] != "=":
                        raise LuaError("expected = after key")
                    tab.hash[key] = self.value()
                    self._sep()
                    continue
            if t[0] == "name":
                n2 = self.peek2()
                if n2 is not None and n2[0] == "op" and n2[1] == "=":
                    self.next()
                    self.next()
                    tab.hash[t[1]] = self.value()
                    self._sep()
                    continue
            tab.array.append(self.value())
            self._sep()

    def value_until(self, closer):
        t = self.next()
        if t is None:
            raise LuaError("unexpected end in key")
        n = self.peek()
        if t[0] == "num" and n is not None and n[1] == closer:
            return _number(t[1])
        if t[0] == "op" and t[1] == "-" and n is not None and n[0] == "num":
            self.next()
            return -_number(n[1])
        if t[0] == "str" and n is not None and n[1] == closer:
            return unquote(t[1])
        # opaque key expression up to the closing bracket
        start, end = t[2], t[3]
        while True:
            n = self.peek()
            if n is None or (n[0] == "op" and n[1] == closer):
                break
            self.next()
            end = n[3]
        return Opaque(self.text[start:end])

    def _sep(self):
        t = self.peek()
        if t is not None and t[0] == "op" and t[1] in (",", ";"):
            self.next()


def _number(s):
    if s[:2] in ("0x", "0X"):
        return int(s, 16)
    if re.fullmatch(r"\d+", s):
        return int(s)
    f = float(s)
    return f


def parse_value(text, pos=0):
    """Parse one value starting at `pos`."""
    return _Parser(text, pos).value()


_ASSIGN_CACHE = {}


def parse_table_assignment(text, lhs):
    """Find `<lhs> = {` at the start of a line and parse that table; None when absent."""
    rx = _ASSIGN_CACHE.get(lhs)
    if rx is None:
        rx = re.compile(r"^[ \t]*" + re.escape(lhs) + r"[ \t]*=[ \t]*\{", re.M)
        _ASSIGN_CACHE[lhs] = rx
    m = rx.search(text)
    if m is None:
        return None
    p = _Parser(text, m.end() - 1)
    return p.value()


_REC = re.compile(r"^t\[(?:(-?\d+)|\"((?:[^\"\\]|\\.)*)\")\]=")


def parse_record_line(line):
    """Parse `t[<id>]=<value>` (one ForeverDB record line). Returns (key, value) or None."""
    m = _REC.match(line)
    if m is None:
        return None
    key = int(m.group(1)) if m.group(1) is not None else unquote('"' + m.group(2) + '"')
    return key, parse_value(line, m.end())
