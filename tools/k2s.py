#!/usr/bin/env python3
"""k2s.py -- move a book from k: sub-entries to nested sections (s:), which replace them.

    tools/k2s.py [--check] OUTLINE SRC_DIR

An old outline entry  k:idNNNNN.MINOR  Title  renders "§N.M" (N the number of the chapter, M the minor).  The same
text is now  s:idXXXXX  Title  under  s:root:chapter  (the path of a section begins with its chapter's number)
with  s:count:1  before the first of a run (the numbers of the sections before the run are not the stacks'
numbers), and an  s:count:N  after it when sections of the chapter follow, so that they go on counting from
where they were.  This script rewrites a book accordingly:

  * every k entry gets a fresh UUID (the next free ones, after the highest in the outline and the chapters);
  * a run of k lines is wrapped in  s:root:chapter / s:count:1  ...  s:root:section  (a  s:count:M  where
    the minor is not the next number);
  * every [[k:idNNNNN.M]] token in the .md files of SRC_DIR (with or without blanks or flags) becomes the
    [[s:idXXXXX]] of its new entry.

--check prints what would change and writes nothing.  The rendered book is the same text, page for page.
"""
import os, re, sys

def main(argv):
    check = "--check" in argv
    args = [a for a in argv if not a.startswith("--")]
    if len(args) != 2:
        sys.exit(__doc__)
    outline, src = args
    lines = open(outline, encoding="utf-8").read().split("\n")
    kre = re.compile(r"^k:(id\d{5})\.(\d+)(\s+.*)?$")
    ids = [int(m) for l in lines for m in re.findall(r"id(\d{5})", l)]
    files = [os.path.join(src, f) for f in sorted(os.listdir(src)) if f.endswith(".md")]
    texts = {f: open(f, encoding="utf-8").read() for f in files}
    ids += [int(m) for t in texts.values() for m in re.findall(r"id(\d{5})", t)]
    nxt = max(ids) + 1 if ids else 1
    mapping, out, i, runs = {}, [], 0, 0
    sec = 0                     # the plain sections (depth 1) counted so far in this chapter
    sre = re.compile(r"^s1?:id\d{5}")
    chapter_line = re.compile(r"^[cdnu]:id\d{5}")
    while i < len(lines):
        m = kre.match(lines[i])
        if not m:
            if chapter_line.match(lines[i]):
                sec = 0
            elif sre.match(lines[i]):
                sec += 1
            out.append(lines[i]); i += 1; continue
        runs += 1
        out.append("s:root:chapter")
        want = None
        while i < len(lines) and kre.match(lines[i]):
            m = kre.match(lines[i]); chap, minor, title = m.group(1), int(m.group(2)), (m.group(3) or "").strip()
            new = "id%05d" % nxt; nxt += 1
            mapping["%s.%d" % (chap, minor)] = new
            if want is None or minor != want:
                out.append("s:count:%d" % minor)
            out.append("s:%s  %s" % (new, title))
            want = minor + 1
            i += 1
        out.append("s:root:section")
        # the stacks counted as sections here; the sections of the chapter that follow go on from where they were
        more = False
        for l in lines[i:]:
            if chapter_line.match(l) or kre.match(l):
                break
            if sre.match(l):
                more = True
                break
        if more:
            out.append("s:count:%d" % (sec + 1))
    n = sum(1 for l in lines if kre.match(l))
    tok = re.compile(r"\[\[(\s*)k:\s*(id\d{5}\.\d+)\s*(\|[^\]]*)?\]\]")
    changed = 0
    for f, t in texts.items():
        def sub(m):
            key = m.group(2)
            if key not in mapping:
                sys.exit("%s: [[k:%s]] is not in the outline" % (f, key))
            return "[[%ss:%s%s]]" % (m.group(1), mapping[key], m.group(3) or "")
        t2, c = tok.subn(sub, t)
        if c:
            changed += c
            texts[f] = t2
    print("%d k entries in %d runs, %d tokens in %d files" % (n, runs, changed, sum(1 for f in files if texts[f] != open(f, encoding="utf-8").read())))
    if not check:
        open(outline, "w", encoding="utf-8").write("\n".join(out))
        for f, t in texts.items():
            if t != open(f, encoding="utf-8").read():
                open(f, "w", encoding="utf-8").write(t)

if __name__ == "__main__":
    main(sys.argv[1:])
