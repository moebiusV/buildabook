#!/usr/bin/env python3
"""a2c.py -- move a book from a: appendix entries to chapters (c:), which replace them.

    tools/a2c.py [--check] OUTLINE SRC_DIR

An appendix was a chapter with three other defaults: the label "Appendix" (short "App"), the number style
letter, and a counter of its own.  Those are directives of a chapter, so the kind is gone.  This script rewrites
a book accordingly:

  * before the first a: row of a run, the directives  c:label:Appendix|App  c:number:letter  c:count:N  (the label
    and style the book gave with  a:label: / a:number: instead, N counting the appendices so far, or the
    a:count: given);
  * the a: rows and a: directives become c: rows and c: directives;
  * when a chapter (a c: row or c: directive) follows the run, the label, style and count of the chapters before it
    are put back first (c:default:label / c:label:..., c:number..., c:count:N);
  * every {{a:idNNNNN...}} token in the .md files of SRC_DIR becomes {{c:idNNNNN...}}.

--check prints what would change and writes nothing.  The rendered text of the book is the same; only the kind
column of number_map.csv ("appendix" -> "chapter") and the token of the #chapter(...) calls of book.typ differ.
"""
import os, re, sys

def main(argv):
    check = "--check" in argv
    args = [a for a in argv if not a.startswith("--")]
    if len(args) != 2:
        sys.exit(__doc__)
    outline, src = args
    lines = open(outline, encoding="utf-8").read().split("\n")
    are = re.compile(r"^a:(id\d{5})(\s+.*)?$")
    adir = re.compile(r"^a:(label|number|count|default|none):(.*)$")
    cdir = re.compile(r"^c:(label|number|count|default|none):(.*)$")
    crow = re.compile(r"^c:id\d{5}")
    out = []
    in_app = False
    a_label = None       # the a: label directive value in force (None = the default Appendix|App)
    a_number = None
    a_next = None        # a:count one-shot
    a_count = 0          # appendices so far
    c_label = ("default", None)   # what the chapters had: ("default",None) | ("label",V) | ("none",None)
    c_number = ("default", None)
    c_count = 0
    c_next = None
    n_app = 0

    def restore():
        o = []
        o.append("c:default:label" if c_label[0] == "default" else "c:none:label" if c_label[0] == "none" else "c:label:" + c_label[1])
        o.append("c:default:number" if c_number[0] == "default" else "c:none:number" if c_number[0] == "none" else "c:number:" + c_number[1])
        o.append("c:count:%d" % (c_count + 1))
        return o

    for l in lines:
        m = are.match(l)
        d = adir.match(l)
        cd = cdir.match(l)
        if d:
            name, v = d.groups()
            if name == "label": a_label = ("label", v) if v != "" else ("none", None)
            elif name == "number": a_number = v
            elif name == "count": a_next = int(v)
            elif name == "default":
                if v == "label": a_label = None
                elif v == "number": a_number = None
                elif v == "count": a_next = 1
            elif name == "none":
                if v == "label": a_label = ("none", None)
                elif v == "number": a_number = "none"
            if in_app:           # in a run: the directive takes effect now, as a c: directive
                out.append("c:" + name + ":" + v)
            continue            # before the run: emitted at the start of the run
        if m:
            if not in_app:
                in_app = True
                lab = a_label or ("label", "Appendix|App")
                out.append("c:none:label" if lab[0] == "none" else "c:label:" + lab[1])
                out.append("c:number:" + (a_number or "letter"))
                out.append("c:count:%d" % (a_next if a_next is not None else a_count + 1))
                a_next = None
            a_count += 1
            n_app += 1
            out.append("c:" + l[2:])
            continue
        if l.startswith("v:id"):      # a volume numbers its chapters and appendices afresh
            c_count = 0
            a_count = 0
        if in_app and (cd or crow.match(l) or l.startswith("v:id")):
            out.extend(restore())
            in_app = False
        if cd:
            name, v = cd.groups()
            if name == "label": c_label = ("label", v) if v != "" else ("none", None)
            elif name == "number": c_number = ("number", v) if v != "none" else ("none", None)
            elif name == "count": c_next = int(v); c_count = int(v) - 1
            elif name == "default":
                if v == "label": c_label = ("default", None)
                elif v == "number": c_number = ("default", None)
                elif v == "count": c_count = 0
            elif name == "none":
                if v == "label": c_label = ("none", None)
                elif v == "number": c_number = ("none", None)
        elif crow.match(l):
            c_count += 1
        out.append(l)
    changed = 0
    files = [os.path.join(src, f) for f in sorted(os.listdir(src)) if f.endswith(".md")]
    tre = re.compile(r"\{\{(\s*)a:")
    for f in files:
        t = open(f, encoding="utf-8").read()
        t2, n = tre.subn(r"{{\1c:", t)
        if n:
            changed += n
            if not check:
                open(f, "w", encoding="utf-8").write(t2)
    print("%d appendix rows, %d tokens in %d files%s" % (n_app, changed, len(files), " (check: nothing written)" if check else ""))
    if not check:
        open(outline, "w", encoding="utf-8").write("\n".join(out))

main(sys.argv[1:])
