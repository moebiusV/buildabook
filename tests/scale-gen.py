#!/usr/bin/env python3
"""scale-gen.py -- generate a synthetic set of volumes of a given size, for tests/scale.sh and the scaled test.

    scale-gen.py DIR VOLUMES ARTICLES_PER_VOLUME [KB_PER_ARTICLE] [--table-rows N] [--page-refs]

Makes DIR/book.conf, outline.txt, filemap.txt, template.typ (a copy of template/book.typ) and one source
directory per volume with one file per article (a chapter): random-ish text, nested sections (s, s2, s3),
figures, cross-references to articles and sections of any volume (c:, s:, f: tokens, page references),
index markers, footnotes and citations; the last volume holds the notes, the references (a bibliography of
a few thousand entries) and the index.  Ids have 7 digits.  Deterministic (a fixed seed).
"""
import os, random, sys

def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    d, nvol, nart = args[0], int(args[1]), int(args[2])
    kb = int(args[3]) if len(args) > 3 else 6
    table_rows = 0
    if "--table-rows" in sys.argv:
        table_rows = int(sys.argv[sys.argv.index("--table-rows") + 1])
    page_refs = "--page-refs" in sys.argv     # page references to other places: they need the PDFs (the plain Markdown copy cannot have them before)
    rnd = random.Random(12345)
    words = ("alpha beta gamma delta river mountain empire theory species element history engine harbour "
             "calculus province dynasty mineral treaty language coast planet orbit glacier doctrine canal "
             "market textile cathedral opera legend island desert volcano archive algebra cable").split()
    os.makedirs(d, exist_ok=True)
    nid = [1]
    def newid():
        nid[0] += 1
        return "id%07d" % nid[0]
    vols = []           # (vol id, [article ids], [section ids])
    outline, filemap = [], []
    articles = []       # (vol index, id)
    sections = []
    figures = []
    plan = []
    for v in range(nvol):
        vid = newid()
        outline.append("v:%s  Volume %d" % (vid, v + 1))
        arts = []
        for a in range(nart):
            aid = newid()
            nsec = rnd.randint(2, 6)
            secs = []
            lines = ["c:%s  Article %d.%d" % (aid, v + 1, a + 1)]
            for s in range(nsec):
                sid = newid(); secs.append((sid, 1)); lines.append("s:%s  Section" % sid)
                if rnd.random() < 0.5:
                    lines.append("s+")
                    for t in range(rnd.randint(1, 3)):
                        tid = newid(); secs.append((tid, 2)); lines.append("s:%s  Subsection" % tid)
                    lines.append("s-")
            figs = []
            for f in range(rnd.randint(0, 3)):
                fid = newid(); figs.append(fid); lines.append("f:%s  Figure" % fid)
            outline.extend(lines)
            fname = "a%06d.md" % (a + 1)
            filemap.append("%s:%s" % (aid, fname))
            arts.append((aid, secs, figs, fname))
            articles.append((v, aid)); sections.extend(s[0] for s in secs); figures.extend(figs)
        plan.append((vid, arts))
    # the notes volume (last): notes, references, index
    nvid = newid()
    outline.append("v:%s  Notes and Index" % nvid)
    ids = {k: newid() for k in ("notes", "refs", "index")}
    for k, t in (("notes", "Notes"), ("refs", "References"), ("index", "Index")):
        outline.append("c:%s  %s" % (ids[k], t))
    filemap += ["%s:notes.md" % ids["notes"], "%s:refs.md" % ids["refs"], "%s:index.md" % ids["index"]]
    nbib = max(10, len(articles) // 10)
    bibkeys = ["b%d" % i for i in range(nbib)]
    terms = ["term%d" % i for i in range(max(20, len(articles) * 3))]
    def para(n):
        return " ".join(rnd.choice(words) for _ in range(n))
    for v, (vid, arts) in enumerate(plan):
        sd = os.path.join(d, "v%d" % (v + 1)); os.makedirs(sd, exist_ok=True)
        for (aid, secs, figs, fname) in arts:
            out = ["# {{c:%s}} — Article" % aid, ""]
            out.append(para(40) + " see {{c:%s}} and {{s:%s}}%s{{fn:A note %s.}} {{ix:%s}}." %
                       (rnd.choice(articles)[1], rnd.choice(sections),
                        (" and page {{page:%s}}" % rnd.choice(sections)) if page_refs else "", para(4), rnd.choice(terms)))
            out.append("")
            for (sid, depth) in secs:
                out.append("%s {{s:%s}} Heading" % ("#" * (depth + 1), sid)); out.append("")
                nbytes = max(1, kb * 1024 // max(1, len(secs)))
                text = []
                while sum(len(t) for t in text) < nbytes:
                    text.append(para(60) + " {{ix:%s}} {{c:%s}} {{cite:%s}}." % (rnd.choice(terms), rnd.choice(articles)[1], rnd.choice(bibkeys)))
                out.append("\n\n".join(text)); out.append("")
            for fid in figs:
                out.append("**{{f:%s}}.** A figure caption %s." % (fid, para(5))); out.append("")
            if table_rows and v == 0 and aid == arts[0][0]:
                out.append("| A | B | C |"); out.append("|---|---|---|")
                for r in range(table_rows):
                    out.append("| r%d | value %d | %s |" % (r, r, para(rnd.randint(2, 12))))
                out.append("")
            open(os.path.join(sd, fname), "w").write("\n".join(out) + "\n")
    nd = os.path.join(d, "v%d" % (nvol + 1)); os.makedirs(nd, exist_ok=True)
    open(os.path.join(nd, "notes.md"), "w").write("# {{c:%s}} — Notes\n\n{{notes}}\n" % ids["notes"])
    bib = []
    for i, k in enumerate(bibkeys):
        bib.append("{{bib:%s author=Author%d, A.; title=Title %s; year=%d; place=City%d; address=http://example.org/%d}}" % (k, i, para(3), 1500 + i % 500, i % 50, i))
    open(os.path.join(nd, "refs.md"), "w").write("# {{c:%s}} — References\n\n%s\n\n{{references}}\n" % (ids["refs"], "\n".join(bib)))
    open(os.path.join(nd, "index.md"), "w").write("# {{c:%s}} — Index\n\n{{index}}\n" % ids["index"])
    open(os.path.join(d, "outline.txt"), "w").write("\n".join(outline) + "\n")
    open(os.path.join(d, "filemap.txt"), "w").write("\n".join(filemap) + "\n")
    conf = ['title "Synthetic"', 'build {', '  template template.typ', '  html-template html.typ', '}', 'set {', '  title "The Synthetic Encyclopaedia"', '  author "Generator"', '  year 2026', '  contents volumes', '}', 'volumes {']
    for v, (vid, arts) in enumerate(plan):
        conf.append('  %s { slug syn-%d  src "v%d" }' % (vid, v + 1, v + 1))
    conf.append('  %s { slug syn-%d  src "v%d" }' % (nvid, nvol + 1, nvol + 1))
    conf.append('}')
    open(os.path.join(d, "book.conf"), "w").write("\n".join(conf) + "\n")
    here = os.path.dirname(os.path.abspath(__file__))
    tpl = os.path.join(here, "..", "template", "book.typ")
    open(os.path.join(d, "template.typ"), "w").write(open(tpl).read())
    open(os.path.join(d, "html.typ"), "w").write(open(os.path.join(here, "..", "template", "book.html.typ")).read())
    print("articles %d, sections %d, figures %d, volumes %d" % (len(articles), len(sections), len(figures), nvol + 1))

main()
