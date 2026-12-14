"""Parse values and error traces the way TLC prints them.

Handles integers, strings, TRUE/FALSE, model values, sequences << >>,
sets { }, records [f |-> v], and functions (k :> v @@ k2 :> v2).
Records and functions become dicts (function keys are stringified),
sequences become lists, sets become sorted lists.
"""
import json
import re

_TOKEN = re.compile(
    r'\s*(<<|>>|\|->|:>|@@|[\[\]{}(),]|"(?:[^"\\]|\\.)*"|-?\d+|[A-Za-z_][A-Za-z0-9_]*)')


def _tokens(text):
    text = text.strip()
    pos, out = 0, []
    while pos < len(text):
        m = _TOKEN.match(text, pos)
        if not m:
            raise ValueError(f"cannot parse TLC value near: {text[pos:pos + 40]!r}")
        out.append(m.group(1))
        pos = m.end()
        while pos < len(text) and text[pos].isspace():
            pos += 1
    return out


def _key(k):
    return k if isinstance(k, str) else json.dumps(k, sort_keys=True)


class _Parser:
    def __init__(self, toks):
        self.toks, self.i = toks, 0

    def peek(self):
        return self.toks[self.i] if self.i < len(self.toks) else None

    def take(self, expect=None):
        tok = self.peek()
        if expect is not None and tok != expect:
            raise ValueError(f"expected {expect!r}, got {tok!r}")
        self.i += 1
        return tok

    def _items(self, close):
        items = []
        while self.peek() != close:
            items.append(self.value())
            if self.peek() == ",":
                self.take()
        self.take(close)
        return items

    def value(self):
        tok = self.peek()
        if tok == "<<":
            self.take()
            return self._items(">>")
        if tok == "{":
            self.take()
            return sorted(self._items("}"), key=lambda v: json.dumps(v, sort_keys=True))
        if tok == "[":
            self.take()
            rec = {}
            while self.peek() != "]":
                field = self.take()
                self.take("|->")
                rec[field] = self.value()
                if self.peek() == ",":
                    self.take()
            self.take("]")
            return rec
        if tok == "(":
            self.take()
            fn = {}
            while True:
                k = self.value()
                self.take(":>")
                fn[_key(k)] = self.value()
                if self.peek() == "@@":
                    self.take()
                    continue
                break
            self.take(")")
            return fn
        self.take()
        if tok is None:
            raise ValueError("unexpected end of value")
        if tok.startswith('"'):
            return tok[1:-1].replace('\\"', '"').replace("\\\\", "\\")
        if tok in ("TRUE", "FALSE"):
            return tok == "TRUE"
        if re.fullmatch(r"-?\d+", tok):
            return int(tok)
        return tok  # model value


def parse(text):
    p = _Parser(_tokens(text))
    v = p.value()
    if p.peek() is not None:
        raise ValueError(f"trailing tokens after value: {p.toks[p.i:p.i + 5]}")
    return v


_VAR_LINE = re.compile(r"^/\\ (\w+) = (.*?)(?=^/\\ |\Z)", re.S | re.M)


def parse_state(block):
    """Parse the '/\\ var = value' lines of one state into {var: value}."""
    return {m.group(1): parse(" ".join(m.group(2).split()))
            for m in _VAR_LINE.finditer(block)}


def parse_trace(output):
    """Return [(label, state_dict)] for the error trace in TLC's output.

    The first label is 'Initial predicate'. A liveness lasso's
    'Back to state N' line is returned as ('Back to state N', {}).
    """
    steps = []
    chunks = re.split(r"\n(?=State \d+: |Back to state \d+)", output)
    for chunk in chunks:
        m = re.match(r"State \d+: <([^>]*)>", chunk)
        if m:
            label = m.group(1).split(" line ")[0]
            body = chunk.split("\n", 1)[1] if "\n" in chunk else ""
            body = body.split("\n\n")[0]
            steps.append((label, parse_state(body)))
            continue
        m = re.match(r"(Back to state \d+)", chunk)
        if m:
            steps.append((m.group(1), {}))
    return steps
