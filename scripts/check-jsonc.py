#!/usr/bin/env python3
"""String-aware JSONC validator: strips // and /* */ comments outside strings,
then drops trailing commas and parses. Rejects un-terminated strings/braces."""
import json
import re
import sys


def strip_jsonc(s: str) -> str:
    out = []
    i, n = 0, len(s)
    in_str = False
    esc = False
    while i < n:
        c = s[i]
        if in_str:
            out.append(c)
            if esc:
                esc = False
            elif c == "\\":
                esc = True
            elif c == '"':
                in_str = False
            i += 1
        elif c == '"':
            in_str = True
            out.append(c)
            i += 1
        elif c == "/" and i + 1 < n and s[i + 1] == "/":
            while i < n and s[i] != "\n":
                i += 1
        elif c == "/" and i + 1 < n and s[i + 1] == "*":
            i += 2
            while i + 1 < n and not (s[i] == "*" and s[i + 1] == "/"):
                i += 1
            i += 2
        else:
            out.append(c)
            i += 1
    s = "".join(out)
    return re.sub(r",\s*([}\]])", r"\1", s)


def main() -> int:
    rc = 0
    for path in sys.argv[1:]:
        try:
            raw = open(path, encoding="utf-8").read()
            json.loads(strip_jsonc(raw) or "{}")
            print(f"OK: {path}")
        except Exception as e:  # noqa: BLE001
            print(f"FAIL: {path}: {e}", file=sys.stderr)
            rc = 1
    return rc


if __name__ == "__main__":
    sys.exit(main())
