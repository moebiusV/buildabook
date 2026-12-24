#!/usr/bin/env python3
# migrate-tokens.py -- convert a book from {{...}} tokens to [[...]] tokens.
#
#   tools/migrate-tokens.py [--write] [--literal-code] FILE-OR-DIRECTORY...
#
# Without --write nothing is changed: what would be is printed.  A directory is walked for .md files (the
# chapters) and .typ files (only the template markers // {{HALF-TITLE}} and // {{FRONT-MATTER}} are changed there);
# rendered/, md/ and hidden directories are left out.  A book whose book.conf says "literal-code yes" (or
# --literal-code) keeps fenced code, code spans and ordinary comments as they are, as the build did.
#
# What it does in a .md file:
#   {{token ...}}    -> [[token ...]]           (a token: c: s: s2: p: d: n: u: v: f: cc: page: anchor: ix: fn:
#                                               bib: cite: notes: toc references index)
#   \{{token         -> \[[token                (the example stays an example)
#   \{{anything else -> {{anything else         ({{ is ordinary text now, so the backslash would be printed)
# and it reports, without changing them: a {{ that is not a token, a [[token that was text and would now be a
# token, and a token whose body holds "]]".  Running it again changes nothing.
#
# Copyright (c) 2026 David Walther.  ISC licence, see COPYING.

import os
import re
import sys
import tempfile

HEAD = re.compile(r"[ \t\r\n]*(?:[cpadnusvfk][0-9]*:|cc:|page:|anchor:|ix:|fn:|bib:|cite:|notes:|"
                  r"(?:toc:all|toc|notes|references|index)[ \t\r\n]*(?=\}\}|\]\]|\|))")
FREE = re.compile(r"[ \t\r\n]*(?:ix:|fn:|bib:|cite:|notes:)")
MARKER = re.compile(r"// \{\{(HALF-TITLE|FRONT-MATTER)\}\}")
FENCE = re.compile(r" {0,3}(`{3,}|~{3,})(.*)")
BRACES = re.compile(r"(\\*)\{\{")


def literal_ranges(text):
    """The fenced code, code spans and ordinary comments of a text, as (first, past-the-last) pairs."""
    ranges = []
    fence = None
    start = pos = 0
    plain = []                      # (first, past) of the stretches outside fences
    plain_from = 0
    for line in text.split("\n"):
        end = pos + len(line)
        m = FENCE.match(line)
        if fence is None:
            if m and not (m.group(1)[0] == "`" and "`" in m.group(2)):
                fence, start = m.group(1), pos
                plain.append((plain_from, pos))
        elif m and m.group(1)[0] == fence[0] and len(m.group(1)) >= len(fence) and not m.group(2).strip():
            ranges.append((start, end))
            fence, plain_from = None, end
        pos = end + 1
    if fence is None:
        plain.append((plain_from, len(text)))
    else:
        ranges.append((start, len(text)))
    token = re.compile(r"<!--(?:(?!-->).)*-->|(?<!`)(`+)(?!`)(?:(?!(?<!`)\1(?!`)).)+?(?<!`)\1(?!`)", re.S)
    for first, past in plain:
        for m in token.finditer(text, first, past):
            s = m.group(0)
            if s.startswith("<!--"):
                if not s.startswith("<!--raw-typst"):
                    ranges.append((m.start(), m.end()))
            elif "\n" not in s:
                ranges.append((m.start(), m.end()))
    return sorted(ranges)


def convert(text, literal_code):
    """The converted text, the changes made and the things to look at, each (line, message)."""
    skip = literal_ranges(text) if literal_code else []
    out, changes, notes = [], [], []
    done = 0

    def line_of(at):
        return text.count("\n", 0, at) + 1

    for m in re.finditer(r"(?<!\\)\\*\[\[", text):
        if HEAD.match(text, m.end()) and (len(m.group(0)) - 2) % 2 == 0 and not any(a <= m.start() < b for a, b in skip):
            notes.append((line_of(m.start()), "this was text and is a token now; write \\[[ to keep it text"))

    for m in BRACES.finditer(text):
        if m.start() < done or any(a <= m.end() - 2 < b for a, b in skip):
            continue
        slashes, brace = len(m.group(1)), m.end() - 2
        known = HEAD.match(text, m.end()) is not None
        close = text.find("}}", m.end())
        if not known:
            if slashes == 1:
                out.append(text[done:m.start()])
                out.append("{{")
                done = m.end()
                changes.append((line_of(brace), "\\{{ -> {{"))
            else:
                notes.append((line_of(brace), "{{ that is not a token is left as it is"))
            continue
        if close < 0:
            if slashes % 2 == 1:
                out.append(text[done:brace])
                out.append("[[")
                done = m.end()
                changes.append((line_of(brace), "\\{{ -> \\[["))
            continue
        body = text[m.end():close]
        if "]]" in body or (body.rstrip().endswith("]") and not FREE.match(body)):
            notes.append((line_of(brace), "the body of this token holds ']' and cannot be written as [[...]]; left as it is"))
            continue
        out.append(text[done:brace])
        out.append("[[" + body + "]]")
        done = close + 2
        changes.append((line_of(brace), "{{%s}}" % " ".join(body.split())[:50]))
    out.append(text[done:])
    return "".join(out), changes, notes


def markers(text):
    changes = [(text.count("\n", 0, m.start()) + 1, m.group(0)) for m in MARKER.finditer(text)]
    return MARKER.sub(r"// [[\1]]", text), changes, []


def replace_file(path, data):
    fd, tmp = tempfile.mkstemp(prefix=".migrate-", dir=os.path.dirname(os.path.abspath(path)))
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(data)
        os.chmod(tmp, os.stat(path).st_mode & 0o7777)
        os.replace(tmp, path)
    except BaseException:
        os.unlink(tmp)
        raise


def says_literal(directory):
    try:
        with open(os.path.join(directory, "book.conf"), encoding="utf-8", errors="replace") as f:
            return re.search(r'^\s*literal-code\s+"?(yes|true|on)\b', f.read(), re.M) is not None
    except OSError:
        return False


def files_of(path):
    if not os.path.isdir(path):
        yield path
        return
    for root, dirs, names in os.walk(path):
        dirs[:] = sorted(d for d in dirs if not d.startswith(".") and d not in ("rendered", "md", "tmp"))
        for name in sorted(names):
            full = os.path.join(root, name)
            if name.endswith((".md", ".typ")) and not os.path.islink(full):
                yield full


def main(argv):
    write = literal = False
    paths = []
    for a in argv:
        if a == "--write":
            write = True
        elif a == "--dry-run":
            write = False
        elif a == "--literal-code":
            literal = True
        elif a.startswith("-"):
            sys.exit("usage: migrate-tokens.py [--write] [--literal-code] FILE-OR-DIRECTORY...")
        else:
            paths.append(a)
    if not paths:
        sys.exit("usage: migrate-tokens.py [--write] [--literal-code] FILE-OR-DIRECTORY...")
    changed = looked = 0
    for top in paths:
        lit = literal or says_literal(top if os.path.isdir(top) else os.path.dirname(top) or ".")
        for path in files_of(top):
            with open(path, "rb") as f:
                data = f.read()
            text = data.decode("utf-8", "surrogateescape")
            new, changes, notes = markers(text) if path.endswith(".typ") else convert(text, lit)
            for line, what in changes:
                print("%s:%d: %s" % (path, line, what))
            for line, what in notes:
                print("%s:%d: note: %s" % (path, line, what))
            looked += len(notes)
            if new != text:
                changed += 1
                if write:
                    replace_file(path, new.encode("utf-8", "surrogateescape"))
    print("%d file(s) %s, %d note(s)" % (changed, "changed" if write else "would change (use --write)", looked))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
