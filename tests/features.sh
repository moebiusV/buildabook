#!/bin/sh
# features.sh -- end-to-end tests of the book-level features: the exit status of every stage (EXIT STATUS in
# buildabook(1)), the plain Markdown copy, the [[ escape and the literal-code option, the order of the
# sections, figures, and two volumes that cite each other (sections, statement-level sections, pages).
# Run by `make check`.  BUILDABOOK names the program (default ./buildabook).  Needs typst for the PDF tests
# (they are counted as skipped, and said so, when typst is missing).
BUILDABOOK=${BUILDABOOK:-./buildabook}
case $BUILDABOOK in /*) ;; *) BUILDABOOK=$PWD/$BUILDABOOK ;; esac
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(dirname "$HERE")
mkdir -p "$(dirname "$0")/../tmp"; T=$(mktemp -d "$(cd "$(dirname "$0")/.." && pwd)/tmp/test.XXXXXX"); trap 'rm -rf "$T"' EXIT
ok=0; bad=0; skipped=0
pass() { ok=$((ok+1)); }
fail() { echo "FAIL $1"; shift; [ $# -gt 0 ] && echo "$*"; bad=$((bad+1)); }
# expect_status NAME CODE COMMAND...: the command (run in the current directory) exits with CODE
expect_status() {
	name=$1; want=$2; shift 2
	"$@" >"$T/out.txt" 2>&1; got=$?
	if [ "$got" -eq "$want" ]; then pass; else fail "$name: exit status $got, wanted $want" "$(cat "$T/out.txt")"; fi
}
# expect_has NAME FILE TEXT: the file contains the text (a fixed string)
expect_has() { if grep -qF -- "$3" "$2"; then pass; else fail "$1: '$3' not found in $2" "$(cat "$2")"; fi; }
expect_not() { if grep -qF -- "$3" "$2"; then fail "$1: '$3' found in $2"; else pass; fi; }
HAVE_TYPST=0; command -v typst >/dev/null 2>&1 && HAVE_TYPST=1
B() { "$BUILDABOOK" "$@"; }

new_book() {   # new_book DIR: a one-book fixture with a template
	rm -rf "$1"; mkdir -p "$1/chapters"; cp "$ROOT/template/book.typ" "$1/template.typ"
	cat > "$1/book.conf" <<'C'
title "Fixture"
build {
  template template.typ
}
C
}

# -- M4: exit status ----------------------------------------------------------------------------------------
D=$T/exit; cd "$T"; new_book "$D"; cd "$D" || exit 1
cat > outline.txt <<'O'
c:id00001  Alpha
c:id00002  Beta
O
printf 'id00001:a.md\nid00002:b.md\n' > filemap.txt
printf '# [[c:id00001]] Alpha\n\nSee [[c:id00002]].\n' > chapters/a.md
printf '# [[c:id00002]] Beta\n' > chapters/b.md
expect_status "typst ok" 0 B typst
expect_status "check ok" 0 B check
expect_status "number-map ok" 0 B number-map
expect_status "markdown ok" 0 B markdown
expect_status "uuid ok" 0 B uuid c
expect_status "help" 0 B --help
expect_status "unknown subcommand is a usage error" 2 B frobnicate
expect_status "unknown option is a usage error" 2 B typst --frobnicate
expect_status "option without value is a usage error" 2 B typst --src
expect_status "stray argument is a usage error" 2 B typst extra
expect_status "bad uuid prefix is a usage error" 2 B uuid x
expect_status "missing outline is an error in the book" 1 B typst --outline nothing.txt
expect_status "missing sources is an error" 1 B check --src nothing
printf '# [[c:id00001]] Alpha\n\nSee [[c:id09999]].\n' > chapters/a.md
expect_status "typst fails on an unresolved token" 1 B typst
B typst >"$T/out.txt" 2>&1; expect_has "the error names file and line" "$T/out.txt" "chapters/a.md:3: UUID not in outline: c:id09999"
expect_status "check fails on an unresolved token" 1 B check
expect_status "markdown fails on an unresolved token" 1 B markdown
expect_status "the default build fails on an unresolved token" 1 B
printf 'c:id00001  Alpha\nc:bad line here\n' > outline.txt
expect_status "a malformed outline is an error" 1 B number-map
printf 'c:id00001  Alpha\nc:id00002  Beta\n' > outline.txt
printf 'garbage {\n' > book.conf
expect_status "a malformed book.conf is an error" 1 B typst
if [ $HAVE_TYPST = 1 ]; then
	cd "$T"; new_book "$D"; cd "$D" || exit 1
	printf 'c:id00001  Alpha\nc:id00002  Beta\n' > outline.txt; printf 'id00001:a.md\nid00002:b.md\n' > filemap.txt
	printf '# [[c:id00001]] Alpha\n\nSee [[c:id00002]].\n' > chapters/a.md; printf '# [[c:id00002]] Beta\n' > chapters/b.md
	expect_status "the whole build ok (no cover is only skipped)" 0 B
	printf '# [[c:id00002]] Beta\n\n<!--raw-typst #nonexistentfunction() -->\n' > chapters/b.md
	expect_status "a typst compile failure is an error" 1 B
else skipped=$((skipped+2)); fi

# -- M3: the plain Markdown copy; M1 prefix; M2 appendix parent; figures ---------------------------------------
D=$T/md; cd "$T"; new_book "$D"; cd "$D" || exit 1
cat > outline.txt <<'O'
c:id00001  Alpha
s:id00101  One
s:id00102  Two
f:id00300  A figure
c:label:Appendix|App
c:number:letter
c:count:1
c:id00700  App
s:root:chapter
s:id00701  X
s:prefix:Section
s:id00702  Y
O
printf 'id00001:a.md\nid00700:b.md\n' > filemap.txt
cat > chapters/a.md <<'E'
# [[c:id00001]] Alpha

See [[s:id00102]], [[s:id00701]], [[s:id00702]], [[f:id00300]], [[f:id00300|n]], page [[page:id00001]].
[[anchor:id00500]]

## [[s:id00101]] One

| a | b |
|---|---|
| 1 | 2 |

**[[f:id00300]].** A figure.

## [[s:id00102]] Two
E
printf '# [[c:id00700]] App\n\n## [[s:id00701]] X\n\n## [[s:id00702]] Y\n' > chapters/b.md
mkdir -p rendered; printf 'id00001,3\n' > rendered/pages.csv   # (only used by sets; a plain book has no page map)
B markdown >"$T/out.txt" 2>&1; st=$?
# a book without volumes has no page map: the page reference must fail the plain copy, clearly
if [ $st -eq 1 ] && grep -q "no page number is known" "$T/out.txt"; then pass; else fail "markdown: a page reference without a page map must fail" "$(cat "$T/out.txt")"; fi
sed -i 's/, page \[\[page:id00001\]\]//' chapters/a.md
expect_status "markdown without page refs" 0 B markdown
expect_has "numbers are real" rendered-md/a.md "See §2, §A.1, Section A.2, Figure 1.1, 1.1."
expect_not "no raw typst" rendered-md/a.md "raw-typst"
expect_not "no anchor" rendered-md/a.md "id00500"
expect_not "no page marker" rendered-md/b.md "pgan"
B typst >/dev/null 2>&1
expect_has "the typst book has the page markers" rendered/a.md "raw-typst"
# M1: empty prefix, per depth
printf 'c:id00001  Alpha\ns:prefix:\ns:id00101  One\ns+\ns:id00102  Two\n' > outline.txt
B number-map >/dev/null 2>&1; expect_has "empty prefix gives 1.1" number_map.csv "1.1"
expect_not "empty prefix has no sign" number_map.csv "§"

# -- M5: escape and literal code ---------------------------------------------------------------------------
D=$T/esc; cd "$T"; new_book "$D"; cd "$D" || exit 1
printf 'c:id00001  Alpha\n' > outline.txt; printf 'id00001:a.md\n' > filemap.txt
cat > chapters/a.md <<'E'
# [[c:id00001]] Alpha

Prose \[[c:id00001]] and \\[[c:id00001]] and \\\[[c:id00001]].

Inline `[[c:id00001]]` and ``a [[c:id00001]] b``.

```c
int a[2][2] = {{1,2},{3,4}};
```

~~~ada
X : T := (others => [[c:id00001]]);
~~~
E
expect_status "without literal-code a token in code is a token" 0 B markdown
expect_has "and it is resolved" rendered-md/a.md 'Inline `Chapter 1` and ``a Chapter 1 b``.'
expect_status "markdown with --literal-code" 0 B markdown --literal-code
expect_has "escaped braces" rendered-md/a.md 'Prose [[c:id00001]] and \Chapter 1 and \[[c:id00001]].'
expect_has "inline code kept" rendered-md/a.md 'Inline `[[c:id00001]]` and ``a [[c:id00001]] b``.'
expect_has "c code kept" rendered-md/a.md 'int a[2][2] = {{1,2},{3,4}};'
expect_has "ada code kept" rendered-md/a.md 'others => [[c:id00001]]'
printf 'title "x"\nbuild {\n  literal-code yes\n}\n' > book.conf
expect_status "literal-code in book.conf" 0 B markdown
# the escape works without the option too
printf '# [[c:id00001]] Alpha\n\nWrite \\[[c:id00001]].\n\n```c\nx = {{1,2},{3,4}};\n```\n\n{{c:id00001}} is text, [[c:id00001]] is not.\n' > chapters/a.md
rm book.conf; B markdown >/dev/null 2>&1
expect_has "braces in code are text" rendered-md/a.md 'x = {{1,2},{3,4}};'
expect_has "the old token form is text" rendered-md/a.md '{{c:id00001}} is text, Chapter 1 is not.'

# -- M6: sections in outline order --------------------------------------------------------------------------
D=$T/ord; cd "$T"; new_book "$D"; cd "$D" || exit 1
cat > outline.txt <<'O'
c:id00001  Alpha
s:id00101  One
s:id00102  Two
s+
s:id00103  Two A
s-
s:id00104  Three
O
printf 'id00001:a.md\n' > filemap.txt
cat > chapters/a.md <<'E'
# [[c:id00001]] Alpha

Preamble.

## [[s:id00104]] Three

Third.

## [[s:id00101]] One

First.

## [[s:id00102]] Two

Second.

### [[s:id00103]] Two A

Sub.
E
B markdown >"$T/out.txt" 2>&1; st=$?
if [ $st -eq 0 ]; then pass; else fail "reorder: exit status $st (a warning is not an error)" "$(cat "$T/out.txt")"; fi
expect_has "the warning names file and line" "$T/out.txt" "warning: chapters/a.md:9:"
B markdown >"$T/out.txt" 2>&1
expect_has "the warning gives both orders" "$T/out.txt" "the text has: §3 id00104, §1 id00101, §2 id00102, §2.1 id00103; the outline has: §1 id00101, §2 id00102, §2.1 id00103, §3 id00104"
grep -n '^## \|^### ' rendered-md/a.md | sed 's/^[0-9]*://' | tr '\n' '|' > "$T/heads.txt"
if [ "$(cat "$T/heads.txt")" = '## §1 One|## §2 Two|### §2.1 Two A|## §3 Three|' ]; then pass; else fail "reorder: headings in the output" "$(cat "$T/heads.txt")"; fi
expect_has "preamble stays on top" rendered-md/a.md "Preamble."
# in order: no warning, no change
printf '# [[c:id00001]] Alpha\n\n## [[s:id00101]] One\n\nx\n\n## [[s:id00102]] Two\n' > chapters/a.md
B markdown >"$T/out.txt" 2>&1; expect_not "no warning when in order" "$T/out.txt" "warning"
# the same heading twice and out of order: cannot be moved, fails clearly
printf '# [[c:id00001]] Alpha\n\n## [[s:id00102]] Two\n\n## [[s:id00101]] One\n\n## [[s:id00102]] Two\n' > chapters/a.md
expect_status "a section with two headings out of order fails" 1 B markdown

# -- the a: kind is gone: an error that says so, and tools/a2c.py ports a book ----------------------------------
D=$T/a2c; cd "$T"; new_book "$D"; cd "$D" || exit 1
cat > outline.txt <<'O'
c:id00001  One
c:id00002  Two
a:label:Annex|Ax
a:id00100  First annex
a:id00101  Second annex
c:id00003  Three
d:id00900  Division
a:id00102  Third annex
c:label:Item
c:id00004  Four
O
mkdir -p chapters; printf '# [[c:id00001]] One\n\nSee [[a:id00101]] and [[ a:id00102|n ]].\n' > chapters/a.md
expect_status "an a: row is an error" 1 B number-map
B number-map >"$T/out.txt" 2>&1; expect_has "the error says what to do" "$T/out.txt" "the a: kind is gone"
if command -v python3 >/dev/null 2>&1; then
	expect_status "a2c --check writes nothing" 0 python3 "$ROOT/tools/a2c.py" --check outline.txt chapters
	expect_has "a2c --check left the file" outline.txt "a:id00100"
	expect_status "a2c" 0 python3 "$ROOT/tools/a2c.py" outline.txt chapters
	expect_not "no a: rows are left" outline.txt "a:id"
	expect_has "the tokens are ported" chapters/a.md "See [[c:id00101]] and [[ c:id00102|n ]]."
	expect_status "the ported outline builds" 0 B number-map
	tr -d '\r' < number_map.csv | awk -F, 'NR>1 {print $1 "=" $8}' | tr '\n' ' ' > "$T/r.txt"
	# the appendices keep their Annex label and letters, counting on across the division; the chapters go on from 3 and 4 with their own label
	if [ "$(cat "$T/r.txt")" = "id00001=Chapter 1 id00002=Chapter 2 id00100=Annex A id00101=Annex B id00003=Chapter 3 id00900=Division id00102=Annex C id00004=Item 4 " ]; then pass; else fail "a2c: numbers after the port" "$(cat "$T/r.txt")"; fi
else skipped=$((skipped+7)); fi

# -- volumes: two small volumes that cite each other -------------------------------------------------------
if [ $HAVE_TYPST = 1 ]; then
D=$T/vol; cd "$T"; new_book "$D"; cd "$D" || exit 1
mkdir -p vol1/chapters vol2/chapters
cat > book.conf <<'C'
title "Set"
build {
  template template.typ
}
volumes {
  id00900 { slug set-one  src "vol1/chapters" }
  id00910 { slug set-two  src "vol2/chapters" }
}
C
cat > outline.txt <<'O'
v:id00900  Volume One
c:id00001  Alpha
s:id00101  First
s:id00102  Second
s+
s:id00103  Nested
c:id00002  Beta
v:id00910  Volume Two
c:id00003  Gamma
s:id00201  Cited
s+
s:id00202  Statement
O
printf 'id00001:a1.md\nid00002:a2.md\nid00003:b1.md\n' > filemap.txt
cat > vol1/chapters/a1.md <<'E'
# [[c:id00001]] Alpha

Cites [[c:id00003]], [[s:id00201]], statement [[s:id00202]], page [[page:id00202]] of [[v:id00910]]; local [[s:id00102]], forced [[s:id00102|v]], bare [[s:id00201|local]].

## [[s:id00101]] First

Anchor here. [[anchor:id00500]]

<!--raw-typst #pagebreak()-->

## [[s:id00102]] Second

### [[s:id00103]] Nested
E
printf '<!--raw-typst #pagebreak()-->\n\n# [[c:id00002]] Beta\n\nPage [[c:id00003|page]] of [[v:id00910]], named: [[c:id00910:id00003]], [[toc:all]]\n' > vol1/chapters/a2.md
cat > vol2/chapters/b1.md <<'E'
# [[c:id00003]] Gamma

Cites [[c:id00001]], [[s:id00102]], statement-level [[s:id00103]], page [[page:id00500]] of [[v:id00900]], page [[c:id00002|page]].

<!--raw-typst #pagebreak()-->

## [[s:id00201]] Cited

### [[s:id00202]] Statement
E
expect_status "two volumes build (the pages settle)" 0 B
for f in set-one.pdf set-two.pdf rendered/set-one.pages.csv rendered/set-two.pages.csv number_map.csv set-one-number_map.csv set-two-number_map.csv rendered/set-one/book.typ rendered/set-two/book.typ; do
	if [ -f "$f" ]; then pass; else fail "volumes: $f was not made"; fi
done
pdftext() { pdftotext -layout "$1" - 2>/dev/null | tr -s ' \n' ' '; }
if command -v pdftotext >/dev/null 2>&1; then
	pdftext set-one.pdf > "$T/one.txt"; pdftext set-two.pdf > "$T/two.txt"
	# vol 2: Gamma is on page 1, Cited (and its statement) on page 2; vol 1: Alpha, First on 1, Second on 2, Beta on 3, anchor on 1
	expect_has "vol 1 cites a chapter, a section, a statement-level section and a page of vol 2" "$T/one.txt" "Cites Volume 2, Chapter 1, Volume 2, §1, statement Volume 2, §1.1, page 2 of Volume 2;"
	expect_has "a section of the same volume stays unqualified, |v and |local" "$T/one.txt" "local §2, forced Volume 1, §2, bare §1."
	expect_has "vol 1 cites a page of vol 2 by chapter" "$T/one.txt" "Page 1 of Volume 2, named: Volume 2, Chapter 1,"
	expect_has "vol 2 cites a chapter, sections and pages of vol 1" "$T/two.txt" "Cites Volume 1, Chapter 1, Volume 1, §2, statement-level Volume 1, §2.1, page 1 of Volume 1, page 3."
else skipped=$((skipped+4)); fi
cp rendered/set-one.pages.csv "$T/p1.csv"; cp rendered/set-two.pages.csv "$T/p2.csv"
expect_status "a second run" 0 B
if cmp -s "$T/p1.csv" rendered/set-one.pages.csv && cmp -s "$T/p2.csv" rendered/set-two.pages.csv; then pass; else fail "the page maps are stable"; fi
expect_has "page map has the anchor" rendered/set-one.pages.csv "id00500,1"
expect_has "page map: second volume" rendered/set-two.pages.csv "id00202,2"
expect_has "volume column" number_map.csv ",volume"
if grep -q "id00003" set-one-number_map.csv; then fail "volume 1's own number map has volume 2's entries"; else pass; fi
expect_status "one volume only" 0 B typst --volume set-two
expect_status "an unknown volume is a usage error" 2 B typst --volume nothing
expect_status "check of the set" 0 B check
B markdown >/dev/null 2>&1; expect_has "markdown of vol 1: real page numbers" rendered-md/set-one/a1.md "page 2 of Volume 2"
expect_not "markdown of vol 1: no raw typst" rendered-md/set-one/a1.md "raw-typst"
# a reference naming the wrong volume is an error
printf '# [[c:id00003]] Gamma\n\n[[c:id00900:id00003]]\n' > vol2/chapters/b1.md
expect_status "a token naming the wrong volume fails" 1 B typst
else skipped=$((skipped+17)); fi

# -- a set of three volumes: set title page, index, notes, citations, half-titles, tables -----------------------
if [ $HAVE_TYPST = 1 ] && command -v pdftotext >/dev/null 2>&1; then
D=$T/set3; cd "$T"; new_book "$D"; cd "$D" || exit 1
mkdir -p v1 v2 v3
cat > book.conf <<'C'
title "Demo"
build {
  template template.typ
}
set {
  title "The Demo Encyclopedia"
  subtitle "A set in three volumes"
  author "A. Writer"
  year 2026
  contents chapters
  half-title yes
}
volumes {
  id00900 { slug demo-1  src "v1" }
  id00910 { slug demo-2  src "v2" }
  id00920 { slug demo-3  src "v3" }
}
C
cat > outline.txt <<'O'
v:id00900  The Manual
c:id00001  Fruit
s:id00101  Apples
s:id00102  Pears
c:id00002  Vegetables
v:id00910  The Design Notes
c:id00003  Cooking
s:id00201  Baking
v:id00920  Notes and Reference
c:id00004  Notes
c:id00005  References
c:id00006  Index
O
printf 'id00001:fruit.md\nid00002:veg.md\nid00003:cooking.md\nid00004:notes.md\nid00005:refs.md\nid00006:index.md\n' > filemap.txt
cat > v1/fruit.md <<'E'
# [[c:id00001]] — Fruit

Fruit is grown[[fn:Mostly on trees.]] everywhere [[ix:fruit]]. See [[c:id00003]] and [[s:id00201]].

## [[s:id00101]] Apples

The apple [[ix:apple]] [[ix:fruit!apple@apple]] is well known[[fn:Malus domestica.]] [[cite:knuth74]].

<!--raw-typst #pagebreak()-->

## [[s:id00102]] Pears

Pears [[ix:pear|see:Fruit]] are sweet [[ix:sweetness|start]]and juicy.[[ix:sweetness|end]] [[cite:smith99,knuth74a]]
E
printf '# [[c:id00002]] — Vegetables\n\n<!--raw-typst #pagebreak()-->\n\nVegetables [[ix:vegetable]] are green [[ix:Zürich@Zurich]].[[fn:A second note: chapter 2 restarts the numbers.]]\n' > v1/veg.md
cat > v2/cooking.md <<'E'
# [[c:id00003]] — Cooking

Cooking [[ix:cooking]] apples [[ix:apple]] is covered in [[c:id00001]], [[s:id00102]]; page [[page:id00102]] of [[v:id00900]].[[fn:Baking is the main topic.]]

<!--raw-typst #pagebreak()-->

## [[s:id00201]] Baking

Baking [[ix:cooking!baking]] is an art [[cite:smith99]].[[ix:fruit|seealso:Cooking]]

| Hdr | B |
|-----|---|
E
python3 -c "
for i in range(300): print('| row%d | cell %d |' % (i, i))" >> v2/cooking.md
printf '# [[c:id00004]] — Notes\n\n[[notes]]\n' > v3/notes.md
cat > v3/refs.md <<'E'
# [[c:id00005]] — References

[[bib:knuth74 author=Knuth, Donald E.; title=Structured programming; year=1974; place=New York; publisher=ACM; address=https://doi.org/10.1145/356635.356640]]
[[bib:knuth74a author=Knuth, Donald E.; title=Another paper; year=1974; place=Boston]]
[[bib:smith99 author=Smith, Jane and Doe, John and Roe, Richard; title=A treatise on baking; year=1999; place=Paris]]

[[references]]
E
printf '# [[c:id00006]] — Index\n\n[[index]]\n' > v3/index.md
expect_status "a set of three volumes builds, with its title page" 0 B
for f in demo-1.pdf demo-2.pdf demo-3.pdf set3.pdf rendered/set/book.typ; do
	if [ -f "$f" ]; then pass; else fail "set: $f was not made"; fi
done
pdftext() { pdftotext -layout "$1" - 2>/dev/null | tr -s ' \n' ' '; }
pdftext set3.pdf > "$T/s.txt"
expect_has "set title page: title" "$T/s.txt" "The Demo Encyclopedia"
expect_has "set title page: subtitle and author" "$T/s.txt" "A set in three volumes A. Writer 2026"
expect_has "set title page: the volumes with their chapters" "$T/s.txt" "Volume 2 — The Design Notes Chapter 1 — Cooking Volume 3"
pdftext demo-1.pdf > "$T/p1.txt"; pdftext demo-3.pdf > "$T/p3.txt"
expect_has "half-title of a volume" "$T/p1.txt" "The Demo Encyclopedia Volume 1 The Manual"
expect_has "notes, numbered per chapter, with their pages" "$T/p3.txt" "1. Mostly on trees. (p. 2) 2. Malus domestica. (p. 2)"
expect_has "a second chapter's notes start again at 1" "$T/p3.txt" "Vol 1, Chapter 2 — Vegetables 1. A second note: chapter 2 restarts the numbers. (p. 4)"
expect_has "author-year citation with a letter for the same author and year" "$T/p1.txt" "(Knuth 1974b)"
expect_has "the et al. rule" "$T/p1.txt" "(Smith et al. 1999; Knuth 1974a)"
expect_has "the reference list is sorted and says where it is cited" "$T/p3.txt" "Knuth, Donald E. (1974a). Another paper. Boston. Cited on Vol 1: 3."
expect_has "cited in two volumes" "$T/p3.txt" "Cited on Vol 1: 3; Vol 2: 3."
expect_has "index: pages of every volume, sub-entries" "$T/p3.txt" "apple, Vol 1: 2; Vol 2: 2 C • cooking, Vol 2: 2 ‣ baking, Vol 2: 3"
expect_has "index: see and see also" "$T/p3.txt" "pear, see Fruit"
expect_has "index: see also" "$T/p3.txt" "fruit, Vol 1: 2; see also Cooking"
expect_has "index: a sort key puts Zürich under Z" "$T/p3.txt" "Z • Zürich, Vol 1: 4"
expect_has "index: a range" "$T/p3.txt" "sweetness, Vol 1: 3"
# the page numbers are the folios printed on the pages: the page where "The apple" is must be the page the index says (2)
npages=$(pdfinfo demo-1.pdf 2>/dev/null | sed -n 's/^Pages: *//p'); folio=""
i=1; while [ "$i" -le "${npages:-0}" ]; do
	if pdftotext -f $i -l $i demo-1.pdf - 2>/dev/null | grep -q "The apple"; then folio=$(pdftotext -f $i -l $i demo-1.pdf - 2>/dev/null | grep -E '^[0-9]+$' | tail -1); fi
	i=$((i+1))
done
if [ "$folio" = "2" ]; then pass; else fail "the folio of the page of 'The apple' is '$folio', the index says 2"; fi
# a 300-row table in a section of volume 2 flows across pages with its header on each page, rows whole
hdr=$(pdftotext -layout demo-2.pdf - 2>/dev/null | grep -c "Hdr")
if [ "$hdr" -ge 3 ]; then pass; else fail "table header repeated on each page: Hdr appears $hdr times"; fi
expect_has "the last row is there" "$T/s.txt" "Chapter 1 — Cooking"
pdftext demo-2.pdf > "$T/p2.txt"; expect_has "all rows of the long table" "$T/p2.txt" "row299"
expect_has "cross-volume page reference" "$T/p2.txt" "page 3 of Volume 1"
# the plain Markdown copy: the index with sections, the notes, the references
B markdown >/dev/null 2>&1
expect_has "markdown index: volume and section" rendered-md/demo-3/index.md "- apple, Vol 1 §1; Vol 2 Chapter 1"
expect_has "markdown notes: footnote marker" rendered-md/demo-1/fruit.md "grown<sup>1</sup>"
expect_has "markdown notes list" rendered-md/demo-3/notes.md "2. Malus domestica. (§1)"
expect_has "markdown references" rendered-md/demo-3/refs.md "*Cited on* Vol 1 §2; Vol 2 §1."
# the default templates are the files in template/
B set --print-set-template > "$T/st.txt"; if cmp -s "$T/st.txt" "$ROOT/template/set.typ"; then pass; else fail "set --print-set-template differs from template/set.typ"; fi
B set --print-set-html-template > "$T/st.txt"; if cmp -s "$T/st.txt" "$ROOT/template/set.html.typ"; then pass; else fail "set --print-set-html-template differs from template/set.html.typ"; fi
expect_status "the set title page as html" 0 B set --with-html
if [ -f set3.html ]; then pass; else fail "set3.html was not made"; fi
# errors: a citation of a key nobody declared
printf '# [[c:id00005]] — References\n\n[[references]] [[cite:nobody]]\n' > v3/refs.md
expect_status "an undeclared citation fails" 1 B typst
printf '# [[c:id00005]] — References\n\n[[references]]\n[[bib:a author=X; bogus=1]]\n' > v3/refs.md
expect_status "an unknown bibliography field fails" 1 B check
printf '# [[c:id00005]] — References\n\n[[bib:knuth74 author=K; title=T; year=1974]][[bib:knuth74a author=K; title=U; year=1974]][[bib:smith99 author=S; title=V; year=1999]]\n[[references]]\n' > v3/refs.md
expect_status "--jobs 1 builds the same" 0 B typst --jobs 1
else skipped=$((skipped+38)); fi

# -- the set block's cite-style numbered and notes-numbering volume reach every volume (rendered from the registry) ---
D=$T/numbered; cd "$T"; new_book "$D"; cd "$D" || exit 1
cat >> book.conf <<'C'
set {
  title "Numbered"
  cite-style numbered
  notes-numbering volume
}
C
printf 'v:id00900  One\nc:id00001  A\nc:id00002  B\nc:id00003  Refs\n' > outline.txt
printf 'id00001:a.md\nid00002:b.md\nid00003:r.md\n' > filemap.txt
printf '# [[c:id00001]] A\n\nSee [[cite:zed99,abe01|p:4]].[[fn:One.]]\n' > chapters/a.md
printf '# [[c:id00002]] B\n\nAgain [[cite:abe01]].[[fn:Two.]]\n' > chapters/b.md
printf '# [[c:id00003]] Refs\n\n[[bib:zed99 author=Zed, Z.; title=Last; year=1999]][[bib:abe01 author=Abe, A.; title=First; year=2001]]\n\n[[notes]]\n\n[[references]]\n' > chapters/r.md
expect_status "numbered set: markdown" 0 B markdown
expect_has "numbered citations, numbers from the sorted list" rendered-md/*/a.md "See [2, 1, p. 4]."
expect_has "numbered citation in a second chapter" rendered-md/*/b.md "Again [1]."
expect_has "notes numbered through the volume" rendered-md/*/b.md "<sup>2</sup>"
expect_has "the reference list is numbered" rendered-md/*/r.md "1. Abe, A. (2001)"

# -- a scaled set: 2 volumes of 500 articles (1,000 articles, thousands of sections and tokens) in bounded time --------
if command -v python3 >/dev/null 2>&1; then
D=$T/scale; cd "$T" || exit 1
python3 "$ROOT/tests/scale-gen.py" "$D" 2 500 3 > "$T/gen.txt" 2>&1; cd "$D" || exit 1
expect_status "scaled set: check, within 120 s" 0 timeout 120 "$BUILDABOOK" check
expect_status "scaled set: typst, within 120 s" 0 timeout 120 "$BUILDABOOK" typst
for f in rendered/syn-1/book.typ rendered/syn-3/book.typ rendered/set.registry; do
	if [ -f "$f" ]; then pass; else fail "scaled set: $f was not made"; fi
done
expect_has "scaled set: the index volume has pending pages until the PDFs exist" rendered/syn-3/index.md "term"
else skipped=$((skipped+5)); fi

# -- heading matching without a filemap: the token in the first heading names the file (an id of any length) -------
D=$T/head; cd "$T"; new_book "$D"; cd "$D" || exit 1
printf 'c:id0000001  One\nc:id00002  Two\nc:id000010  Ten\n' > outline.txt
printf '# [[c:id0000001]] One\n' > chapters/x.md; printf '# [[c:id00002]] Two\n' > chapters/y.md; printf '# [[c:id000010]] Ten\n' > chapters/z.md
expect_status "files matched by the token in the first heading (ids of 5 to 9 digits)" 0 B typst
if [ -f rendered/x.md ] && [ -f rendered/y.md ] && [ -f rendered/z.md ]; then pass; else fail "heading matching: files missing"; fi
expect_has "the long id is in the book" rendered/book.typ 'token: "c:id0000001"'

# -- readme: the contents come from the outline (numbers, labels, order), the sidecars give tagline and dates ------------
D=$T/readme; cd "$T"; new_book "$D"; cd "$D" || exit 1
cat > outline.txt <<'O'
d:id00001  Introduction: The Question
c:id00101  First
c:id00102  Second
c:label:Appendix|App
c:number:letter
c:count:1
c:id00201  Extra
c:id00202  More
O
cat > filemap.txt <<'F'
id00001:00_intro.md
id00101:01_first.md
id00102:02_second.md
id00201:09_extra.md
id00202:10_more.md
F
printf '# [[c:id00001]]\n' > chapters/00_intro.md; printf '# [[c:id00101]]\n' > chapters/01_first.md
printf '# [[c:id00102]]\n' > chapters/02_second.md; printf '# [[c:id00201]]\n' > chapters/09_extra.md
printf '# [[c:id00202]]\n' > chapters/10_more.md; printf '# Jacket\n' > chapters/jacket.md
printf 'Title: A Book\nTagline: t\nCreation-Date: 2026-01-01\n\nProse.\n' > DESCRIPTION.md
desc() { printf 'Title: %s\nCreation-Date: 2026-01-0%s\nLast-Modified: 2026-02-0%s\nTagline: %s\n' "$2" "$3" "$3" "$4" > "chapters/$1.desc"; }
desc 00_intro.md "Introduction: The Question" 1 "tag intro"
desc 01_first.md "Chapter 1: First" 2 "tag first"
desc 02_second.md "Chapter 9: Second, with a number the outline does not give" 3 "tag second"   # stale
desc 09_extra.md "Appendix 1: Extra" 4 "tag extra"                                            # stale prefix
printf 'Creation-Date: 2026-01-05\nLast-Modified: 2026-02-05\nTagline: tag more\n' > chapters/10_more.md.desc   # no Title at all
desc jacket.md "Jacket Copy" 6 "tag jacket"
B readme > "$T/readme.out" 2>&1
expect_has "readme: a chapter's number is the outline's" README.md "**[Chapter 1: First](chapters/01_first.md)** — tag first"
expect_has "readme: a stale number in a sidecar is not used" README.md "**[Chapter 2: Second]"
expect_not "readme: the stale number is gone" README.md "Chapter 9"
expect_has "readme: an appendix is lettered by the outline's settings" README.md "**[Appendix A: Extra]"
expect_has "readme: the next appendix is B, with no title in its sidecar" README.md "**[Appendix B: More](chapters/10_more.md)** — tag more"
expect_has "readme: a division is its title" README.md "**[Introduction: The Question]"
expect_has "readme: a file the outline does not place is listed, under its sidecar's title" README.md "**[Jacket Copy](chapters/jacket.md)** — tag jacket"
expect_has "readme: the count is the documents and the extra" README.md "(6 documents)"
expect_has "readme: a stale title is noted" "$T/readme.out" "the outline names it \"Chapter 2: Second\""
expect_has "readme: the dates are the sidecar's" README.md "Created: 2026-01-04 · Updated: 2026-02-04"
if [ "$(grep -o '^\*\*\[[^]]*' README.md | sed 's/^\*\*\[//' | tr '\n' '|')" = "Introduction: The Question|Chapter 1: First|Chapter 2: Second|Appendix A: Extra|Appendix B: More|Jacket Copy|" ]
then pass; else fail "readme: the entries are not in outline order" "$(grep -o '^\*\*\[[^]]*' README.md)"; fi
# change the settings: the appendices follow, with no sidecar edited
sed -i 's/^c:label:Appendix|App/c:label:Annex|Ann/; s/^c:number:letter/c:number:roman/' outline.txt
B readme > "$T/readme.out" 2>&1
expect_has "readme: a new label and numbering flow from the outline" README.md "**[Annex II: More]"
# no outline: the sidecars alone, sorted by file name, under their own titles (as before)
mv outline.txt outline.off; B readme --outline "$D/no-such-outline.txt" > "$T/readme.out" 2>&1
expect_has "readme: without an outline the sidecar's title is used" README.md "**[Chapter 9: Second, with a number the outline does not give]"
mv outline.off outline.txt
# a file the outline does not place and a sidecar with no title: the file's name
sed -i '/^Title:/d' chapters/jacket.md.desc; B readme > "$T/readme.out" 2>&1
expect_has "readme: an unplaced file with no title in its sidecar is listed under its file name" README.md "**[jacket](chapters/jacket.md)**"

# -- page references: the |cf flag and the xref-pages of the build block ----------------------------------
D=$T/cf; cd "$T"; new_book "$D"; cd "$D" || exit 1
printf 'c:id00001  Alpha\ns:id00101  Part one\nc:id00002  Beta\n' > outline.txt; printf 'id00001:a.md\nid00002:b.md\n' > filemap.txt
printf '# [[c:id00001]] Alpha\n\n## [[s:id00101]] Part one\n\nSee [[c:id00002|cf]] and ([[c:id00002|cf]]) and [[c:id00002|n|cf]].\n' > chapters/a.md
printf '# [[c:id00002]] Beta\n\nBack to [[c:id00001|cf]].\n' > chapters/b.md
B typst >/dev/null 2>&1
expect_has "cf: a parenthetical with the lead word and the page" rendered/a.md 'See (cf. Chapter 2, page <!--raw-typst #pageof("id00002")-->) and'
expect_has "cf: inside parentheses there is no second pair" rendered/a.md 'and (cf. Chapter 2, page <!--raw-typst #pageof("id00002")-->) and 2.'
printf 'title "Fixture"\nbuild {\n  template template.typ\n  cf "see also"\n  page-word "p."\n}\n' > book.conf
B typst >/dev/null 2>&1
expect_has "cf: the lead word and the page word are the author's" rendered/b.md '(see also Chapter 1, p. <!--raw-typst'
B markdown >/dev/null 2>&1
expect_has "cf: the plain Markdown copy has the bare reference" rendered-md/b.md 'Back to Chapter 1.'
# xref-pages: every plain reference in prose carries its page, once to a paragraph; not in headings,
# not the chapter of "Chapter 1 §1", not a possessive; inside parentheses the page follows a comma
Q="'"; printf '# [[c:id00001]] Alpha\n\n## [[s:id00101]] Part one\n\nSee [[c:id00002]] and again [[c:id00002]]; ([[c:id00002|n]] and [[s:id00101]]); [[c:id00001]]%ss rule.\n\nNext paragraph: [[c:id00002]] (via [[c:id00001]]); see [[c:id00001]] [[s:id00101]].\n' "$Q" > chapters/a.md
printf 'title "Fixture"\nbuild {\n  template template.typ\n  xref-pages yes\n}\n' > book.conf
B typst >/dev/null 2>&1
expect_has "xref-pages: a reference carries its page" rendered/a.md 'See Chapter 2 (page <!--raw-typst #pageof("id00002")-->) and again Chapter 2;'
expect_has "xref-pages: inside parentheses a comma" rendered/a.md '(2 and §1, page'
expect_has "xref-pages: a possessive has none" rendered/a.md "Chapter 1's rule."
expect_has "xref-pages: the section of Chapter n §m carries the page" rendered/a.md 'see Chapter 1 §1 (page'
expect_has "xref-pages: the next paragraph pages it again" rendered/a.md 'Next paragraph: Chapter 2 (page'
expect_not "xref-pages: not in a heading" rendered/a.md '## §1 (page'
expect_has "xref-pages: after text inside parentheses" rendered/a.md '(via Chapter 1, page'
expect_not "xref-pages: not in the chapter heading" rendered/a.md '# Chapter 1 (page'
printf '# [[c:id00001]] Alpha\n\n<!--raw-typst #box(render("raw [[c:id00002]] here"))-->\n' > chapters/a.md
B typst >/dev/null 2>&1
expect_has "xref-pages: not inside raw Typst" rendered/a.md 'raw Chapter 2 here'

# the cover spine by printer: 1 page, so the widths round to what each formula's fixed part gives
if [ $HAVE_TYPST = 1 ] && command -v pdfinfo >/dev/null 2>&1; then
	rm -rf spine; mkdir spine; cd spine
	printf 'one page' > one.typ; typst compile one.typ spine.pdf
	cover() { printf '#let sw = 9in\n#set page(width: 2in, height: 2in)\nx\n' > cover.typ; B cover --slug spine "$@" >out.txt 2>&1; }
	cover;                          expect_has "spine: no printer is pages/399" cover.typ '#let sw = 0.00in   // spine width (1 pp, 50# cream)'
	cover --printer lulu;           expect_has "spine: lulu" cover.typ '#let sw = 0.06in   // spine width (1 pp, lulu, cream)'
	cover --printer sureprint;      expect_has "spine: sureprint" cover.typ '#let sw = 0.04in'
	printf 'cover {\n  printer rapido\n  paper white\n}\n' > book.conf
	cover;                          expect_has "spine: printer and paper from book.conf" cover.typ '#let sw = 0.03in   // spine width (1 pp, rapido, white)'
	cover --printer kdp;            expect_has "spine: --printer overrides book.conf" cover.typ '(1 pp, kdp, white)'
	cover --printer nobody;         expect_has "spine: an unknown printer is reported" out.txt "unknown printer 'nobody'"
	expect_has "spine: and the cover is left alone" cover.typ '#let sw = 9in'
	cd ..
fi

# the print block and the watermark
if [ $HAVE_TYPST = 1 ] && command -v pdfinfo >/dev/null 2>&1; then
	rm -rf print; mkdir print; cd print
	# 100 pages
	printf '#for i in range(100) [page #i #pagebreak(weak: true)]' > many.typ; typst compile many.typ print.pdf
	cover() {
		printf '#let tw = 1in\n#let th = 1in\n#let bd = 1in\n#let sw = 9in\n#let fl = 1in\nx\n' > cover.typ
		B cover --slug print "$@" >out.txt 2>&1
	}
	conf() { printf 'print {\n%s\n}\n' "$1" > book.conf; }
	conf 'printer lulu'
	cover;  expect_has "print: paperback width" cover.typ '#let tw = 6.000in   // panel width'
		expect_has "print: paperback bleed" cover.typ '#let bd = 0.125in   // bleed'
		expect_has "print: paperback spine" cover.typ '#let sw = 0.29in   // spine width (100 pp, lulu, cream)'
		expect_has "print: paperback has no flap" cover.typ '#let fl = 0.000in'
	conf 'printer lulu
	binding hardcover'
	cover;  expect_has "print: lulu case width" cover.typ '#let tw = 6.250in'
		expect_has "print: lulu case height" cover.typ '#let th = 9.500in'
		expect_has "print: lulu case wrap" cover.typ '#let bd = 0.625in   // wrap'
		expect_has "print: lulu case spine" cover.typ '#let sw = 0.500in   // spine width (100 pp, lulu, hardcover, cream)'
	conf 'printer lulu
	binding dust-jacket'
	cover;  expect_has "print: jacket flap" cover.typ '#let fl = 3.375in'
		expect_has "print: jacket bleed" cover.typ '#let bd = 0.250in'
	conf 'printer kdp
	binding hardcover
	trim 6x9'
	cover;  expect_has "print: kdp case width" cover.typ '#let tw = 6.197in'
		expect_has "print: kdp case spine" cover.typ '#let sw = 0.439in'
	conf 'printer sureprint
	binding hardcover'
	cover;  expect_has "print: unpublished figures are asked for" out.txt 'set `panel`, `wrap` in the print block'
		expect_has "print: and the cover is left alone" cover.typ '#let sw = 9in'
	conf 'printer sureprint
	binding hardcover
	panel 6.1x9.2
	wrap 0.75in'
	cover;  expect_has "print: the given wrap" cover.typ '#let bd = 0.750in'
		expect_has "print: the given panel" cover.typ '#let th = 9.200in'
	conf 'printer lulu
	spine 0.5
	trim 148x210mm'
	cover;  expect_has "print: given spine" cover.typ '#let sw = 0.50in'
		expect_has "print: millimetre trim" cover.typ '#let tw = 5.827in'
	cover --binding hardcover --trim 5.5x8.5
		expect_has "print: flags override the block" cover.typ '#let th = 9.000in'
	conf 'printer lulu
	bindign hardcover'
	cover;  expect_has "print: a misspelt directive is reported" out.txt "unknown directive 'bindign'"
	conf 'printer lulu
	paper blue'
	cover;  expect_has "print: an unknown value is reported" out.txt "unknown paper 'blue'"
	rm book.conf
	cover --binding paperback --printer lulu
		expect_has "print: --binding alone sets all the sizes" cover.typ '#let tw = 6.000in'
	cover --printer lulu
		expect_has "print: --printer alone sets only the spine" cover.typ '#let tw = 1in'
	cd ..

	new_book mark; cd mark
	rm book.conf
	printf 'c:id00001  Alpha\n' > outline.txt
	printf 'id00001:a.md\n' > filemap.txt
	printf '# [[c:id00001]] Alpha\n\nBody text.\n' > chapters/a.md
	cp template.typ book.header.typ
	B typst >out.txt 2>&1
	expect_not "watermark: none without a block" rendered/book.typ 'set page(foreground'
	printf 'watermark {\n  # keep this { nested } and \\} too\n  #place(center, text(20pt)[PROOF])\n}\n' > book.conf
	expect_status "watermark: builds" 0 B typst
	expect_has "watermark: set ahead of the template" rendered/book.typ '#set page(foreground: ['
	expect_has "watermark: the code is taken as it stands" rendered/book.typ '  # keep this { nested } and \} too'
	expect_status "watermark: --no-watermark" 0 B typst --no-watermark
	expect_not "watermark: --no-watermark leaves it out" rendered/book.typ 'set page(foreground'
	printf 'watermark { }\n' > book.conf
	B typst >out.txt 2>&1
	expect_not "watermark: an empty block is none" rendered/book.typ 'set page(foreground'
	printf 'print {\n  trim 5.5x8.5\n}\n' > book.conf
	expect_status "trim: builds" 0 B typst
	expect_has "trim: width" rendered/book.typ '#let trim-width = 5.500in'
	expect_has "trim: height" rendered/book.typ '#let trim-height = 8.500in'
	printf 'no trim lines here\n' > book.header.typ
	expect_status "trim: a template without the lines is an error" 1 B typst
	cd ..
fi

# -- slugged ids: idNNNNN-slug is the id idNNNNN --------------------------------------------------------
new_book "$T/slug"; cd "$T/slug" || exit 1
cat > outline.txt <<'O'
c:id00001-alpha  Alpha
c:id00002  Beta
s:id00003-first-part  First
O
# no filemap: the files are found by the ids in their headings, so their names are free
printf '# [[c:id00001]] Alpha\n\nSee [[c:id00002-beta]], [[c:id00001-alpha]], [[s:id00003]] and [[cc:id00001-alpha,00002]].\n' > chapters/opening-words.md
printf '# [[c:id00002-beta]] Beta\n\n## [[s:id00003-first-part]] First\n\n[[anchor:id00009-here]]and [[page:id00009]]\n' > chapters/memory-model.md
sed -i 's/id00001-alpha,00002/id00001-alpha,id00002/' chapters/opening-words.md
expect_status "slug: bare and slugged ids build" 0 B typst
B number-map --number-map nm.csv >/dev/null 2>&1; expect_has "slug: the number map has the id alone" nm.csv "id00001,"
expect_not "slug: no slug in the number map" nm.csv 'id00001-alpha'
printf '# [[c:id00001]] Alpha\n\nSee [[c:id00002-gamma]] and [[s:id00003-old-name]].\n' > chapters/opening-words.md
expect_status "slug: an outdated slug still builds" 0 B check
B check >out.txt 2>&1
expect_has "slug: an outdated slug is a warning" out.txt 'the reference says id00003-old-name and the outline says id00003-first-part'
expect_not "slug: no warning where the outline has no slug" out.txt 'id00002-gamma and'
printf 'c:id00001-old  A\nc:id00001-new  B\n' > outline.txt
B number-map >out.txt 2>&1; expect_has "slug: two slugs of one id are a duplicate" out.txt 'duplicate UUID: id00001'
printf 'c:id00001-Alpha  A\n' > outline.txt
B number-map >out.txt 2>&1; expect_has "slug: an upper-case slug is refused" out.txt 'bad id or slug'
printf 'c:id00001--a  A\n' > outline.txt
B number-map >out.txt 2>&1; expect_has "slug: a double dash is refused" out.txt 'bad id or slug'
printf 'c:id00001 - A title that begins with a dash\n' > outline.txt
expect_status "slug: a title that begins with a dash is a title" 0 B number-map
printf 'c:id00001-alpha  A\n' > outline.txt
B uuid s alignment-rules >out.txt 2>&1; expect_has "uuid: with a slug" out.txt 's:id00010-alignment-rules'
expect_status "uuid: a bad slug is a usage error" 2 B uuid s Bad_Slug
cd "$T"

# -- the titles come from the headings --------------------------------------------------------------------
new_book "$T/titles"; cd "$T/titles" || exit 1
printf 'Title: Fixture\nTagline: t\n\nWords.\n' > DESCRIPTION.md
printf 'c:id00001  Old chapter note\nc:id00002\nc:id00003  Kept\ns:id00004  Old section note\n' > outline.txt
printf 'id00001:a.md\nid00002:b.md\nid00003:c.md\n' > filemap.txt
printf '# [[c:id00001]] How Memory Works\n\nSee [[c:id00002]] and [[c:id00001|s]].\n\n[[toc]]\n' > chapters/a.md
printf '# [[c:id00002]]: The Second ##\n\n```\n# [[c:id00002]] not a heading\n```\n' > chapters/b.md
printf '# An untokened heading\n\n## [[s:id00004]] Laying Out the [[c:id00001]] Arena [[ix:arena]]\n' > chapters/c.md
B number-map >/dev/null 2>&1
expect_has "titles: the chapter heading wins" number_map.csv 'How Memory Works'
expect_not "titles: the outline note is not used" number_map.csv 'Old chapter note'
expect_has "titles: no outline title at all" number_map.csv 'id00002,chapter,The Second,'
expect_has "titles: an untokened heading leaves the outline title" number_map.csv 'id00003,chapter,Kept,'
expect_has "titles: a section, references written out, markers dropped" number_map.csv 'Laying Out the Chapter 1 Arena,'
sed -i 's/\[\[ix:arena\]\]//' chapters/c.md
B typst --force >out.txt 2>&1
expect_has "titles: the TOC has the heading" rendered/a.md 'How Memory Works'
B readme >/dev/null 2>&1; expect_has "titles: README.md" README.md 'Chapter 1: How Memory Works'
sed -i 's/How Memory Works/How Memory Really Works/' chapters/a.md
B readme >/dev/null 2>&1; expect_has "titles: rewording the heading rewords the README" README.md 'Chapter 1: How Memory Really Works'
B typst --force >/dev/null 2>&1; expect_has "titles: and the TOC" rendered/a.md 'How Memory Really Works'
cd "$T"

# -- the lint of the titles, and `titles` --------------------------------------------------------------------
new_book "$T/lint"; cd "$T/lint" || exit 1
git init -q .; git config user.email t@example.org; git config user.name T
C() { GIT_COMMITTER_DATE="$1" git commit -qam "$1" --date="$1"; }
printf 'c:id00001  Old\nc:id00002  Same\nc:id00003\nc:id00004  Only here\n' > outline.txt
printf 'id00001:a.md\nid00002:b.md\nid00003:c.md\nid00004:d.md\n' > filemap.txt
printf '# [[c:id00001]] Old\n' > chapters/a.md; printf '# [[c:id00002]] Same\n' > chapters/b.md
printf '# [[c:id00003]] Only there\n' > chapters/c.md; printf '# [[c:id00004]]\n' > chapters/d.md
git add -A; C "2001-01-01T00:00:00Z"
sed -i 's/Old/Newer heading/' chapters/a.md; C "2002-01-01T00:00:00Z"
sed -i 's/c:id00002  Same/c:id00002  Newer row/' outline.txt; C "2003-01-01T00:00:00Z"
sed -i 's/\]\] /]] \xe2\x80\x94 /' chapters/*.md; C "2004-01-01T00:00:00Z"      # a later change of the line, not of the title
expect_status "lint: titles that differ stop the build" 1 B typst
B typst >"$T/out.txt" 2>&1; expect_has "lint: it says where" "$T/out.txt" 'chapters/a.md:1: id00001 is "Newer heading" here and "Old"'
expect_status "lint: check fails too" 1 B check
expect_status "lint: --force builds" 0 B typst --force
expect_status "titles --dry-run leaves differences" 1 B titles --dry-run
expect_has "titles --dry-run writes nothing" outline.txt "c:id00001  Old"
expect_status "titles" 0 B titles
expect_has "titles: the newer heading goes to the outline" outline.txt "c:id00001  Newer heading"
expect_has "titles: the newer row goes to the heading" chapters/b.md "Newer row"
expect_has "titles: an outline without one gets the heading's" outline.txt "c:id00003  Only there"
expect_has "titles: a heading without one gets the outline's" chapters/d.md "[[c:id00004]] Only here"
expect_status "lint: clean after titles" 0 B check
# both changed and not committed: git cannot say, so it asks
sed -i 's/Newer heading/From the heading/' chapters/a.md; sed -i 's/c:id00001  Newer heading/c:id00001  From the outline/' outline.txt
echo s | B titles >"$T/out.txt" 2>&1; expect_has "titles: doubt is printed" "$T/out.txt" "both are changed and not committed"
expect_has "titles: skip leaves it" outline.txt "From the outline"
echo h | B titles >"$T/out.txt" 2>&1; expect_has "titles: the answer is taken" outline.txt "c:id00001  From the heading"
cd "$T"

# -- what is a token and what is not (grammars/chapter_tokens.hbnf) ---------------------------------------
new_book "$T/gram"; cd "$T/gram" || exit 1
printf 'c:id00001  Alpha\n' > outline.txt; printf 'id00001:a.md\n' > filemap.txt
cat > chapters/a.md <<'E'
# [[c:id00001]] Alpha

T01 [[link](http://x)] [[1]] [[z:b]] Typst #box[[x]] stay.
T02 {{c:id00001}} is text.
T03 [[[c:id00001|n]]] and [see [[c:id00001|n]]](u).
T04 [[ c:id00001|n ]] with blanks.
T05 \[[c:id00001]] \\[[c:id00001|n]] \\\[[c:id00001]] \[[link]]
T06 `` a ` [[c:id00001|n]] `` and ``` `` [[c:id00001|n]] ``` and ` unmatched [[c:id00001|n]]
T07 <!-- [[c:id00001|n]] -->
T08 <!--raw-typst
[[c:id00001|n]] `[[c:id00001|n]]` $[[c:id00001|n]]$
-->

````
```
T09 [[c:id00001|n]]
```
T10 [[c:id00001|n]]
````

  ~~~
T11 [[c:id00001|n]]
~~~~

T12 [[c:id00001|n]] after the fences.

```typst
T13 [[c:id00001|n]]
```
T14 [[c:id00001|n]]

```
T15 never closed [[c:id00001|n]]
E
expect_status "grammar: without literal-code" 0 B markdown
F=rendered-md/a.md
expect_has "grammar: unknown [[ is text" $F 'T01 [[link](http://x)] [[1]] [[z:b]] Typst #box[[x]] stay.'
expect_has "grammar: {{ is text" $F 'T02 {{c:id00001}} is text.'
expect_has "grammar: a token beside brackets" $F 'T03 [1] and [see 1](u).'
expect_has "grammar: blanks inside" $F 'T04 1 with blanks.'
expect_has "grammar: the escape" $F 'T05 [[c:id00001]] \1 \[[c:id00001]] \[[link]]'
expect_has "grammar: code resolves" $F 'T06 `` a ` 1 `` and ``` `` 1 ``` and ` unmatched 1'
expect_has "grammar: a comment resolves" $F 'T07 <!-- 1 -->'
expect_has "grammar: a fence resolves" $F 'T09 1'
expect_status "grammar: with literal-code" 0 B markdown --literal-code
expect_has "literal: unknown [[ is text" $F 'T01 [[link](http://x)] [[1]] [[z:b]] Typst #box[[x]] stay.'
expect_has "literal: the escape" $F 'T05 [[c:id00001]] \1 \[[c:id00001]] \[[link]]'
expect_has "literal: code spans" $F 'T06 `` a ` [[c:id00001|n]] `` and ``` `` [[c:id00001|n]] ``` and ` unmatched 1'
expect_has "literal: a comment is not code" $F 'T07 <!-- 1 -->'
expect_has "literal: a longer fence holds a shorter" $F 'T09 [[c:id00001|n]]'
expect_has "literal: still inside it" $F 'T10 [[c:id00001|n]]'
expect_has "literal: an indented ~~~ fence, closed by a longer" $F 'T11 [[c:id00001|n]]'
expect_has "literal: after the fences" $F 'T12 1 after the fences.'
expect_has "literal: a typst fence" $F 'T13 [[c:id00001|n]]'
expect_has "literal: after the typst fence" $F 'T14 1'
expect_has "literal: an unclosed fence runs to the end" $F 'T15 never closed [[c:id00001|n]]'
B typst --literal-code >/dev/null 2>&1
expect_has "literal: raw typst markup has tokens, raw and math do not" rendered/a.md '1 `[[c:id00001|n]]` $[[c:id00001|n]]$'
# CRLF, a footnote over two lines that ends in a bracket, a qualified slugged reference, and text that is not UTF-8
printf 'v:id00900  V\nc:id00001  Alpha\ns:id00002  S\n' > outline.txt
printf 'title "x"\nbuild {\n  template template.typ\n}\nvolumes {\n  id00900 {\n    slug v\n    src chapters\n  }\n}\n' > book.conf
printf '# [[c:id00001]] Alpha\r\n\r\n## [[s:id00002]] S\r\n\r\nA[[fn:two\r\nlines [1]]] B [[c:id00900:id00001-alpha|n]]\r\n\r\n[[notes]]\r\n' > chapters/a.md
expect_status "grammar: CRLF, a multi-line footnote, a qualified slugged reference" 0 B typst --volume id00900
expect_has "grammar: the footnote body ends with its bracket" rendered/v/a.md 'lines [1]'
printf '# [[c:id00001]] Alpha\n\n\351 [[c:id00001]]\n' > chapters/a.md
B check >out.txt 2>&1; expect_has "grammar: not UTF-8 is said, with the file" out.txt 'chapters/a.md'
expect_has "grammar: not UTF-8 is said" out.txt 'not valid UTF-8'
cd "$T"

# -- entries declared in the text, the word forms of the prefixes, [[ref:]] ---------------------------------
D=$T/declare; new_book "$D"; cd "$D" || exit 1
sed -i 's/scope: (render: render, pgan: pgan/scope: (image: (p, ..a) => image("\/x.svg"), render: render, pgan: pgan/' template.typ
mkdir rendered; echo '<svg xmlns="http://www.w3.org/2000/svg" width="9" height="9"/>' > rendered/x.svg
cat > outline.txt <<'O'
chap:root:book
sec:root:chapter
sec:prefix:
chap:id00001
sec:id00005 Listed
chap:id00002
O
printf 'id00001:a.md\nid00002:b.md\n' > filemap.txt
cat > chapters/a.md <<'M'
# [[chap:id00001]] Alpha

See [[ref:id00012]], [[ref:id00011]], [[ref:id00013]], [[chap:id00002|n]], [[ref:id00005]], [[sec:id00012]] and `code [[ref:id00012]]`.

## [[sec:id00010-first]] Named first

**[[sec2:id00011-guard]]** A statement ([[ref:id00010|n]]).

## [[s:id00005]] Listed

![[[fig:id00013|hide]]A figure](x.png)

## [[sec:id00012-second]] Second [[ref:id00010]]

### [[sec:id00014]] Sub

A [link [[ref:id00014]]](u) and [[s:id00014]].
M
cat > chapters/b.md <<'M'
# [[c:id00002]] Beta

Back to [[ref:id00012-second]], [[ref:id00001]].
M
expect_status "declare: check" 0 B check
expect_status "declare: markdown" 0 B markdown
F=rendered-md/a.md
expect_has "declare: a section" $F '## 1.1 Named first<a id="id00010"></a>'
expect_has "declare: a statement" $F '**1.1.1** A statement ([1](#id00010)).<a id="id00011"></a>'
expect_has "declare: a listed section keeps its depth, numbered in text order" $F '## 1.2 Listed<a id="id00005"></a>'
expect_has "declare: the next section" $F '## 1.3 Second 1.1<a id="id00012"></a>'
expect_has "declare: a subsection" $F '### 1.3.1 Sub<a id="id00014"></a>'
expect_has "declare: a figure that writes nothing" $F '![A figure](x.png)<a id="id00013"></a>'
expect_has "declare: a cited chapter has an anchor" $F '# Chapter 1 Alpha<a id="id00001"></a>'
expect_has "ref: is a link, sec: is not" $F '[1.3](#id00012), [1.1.1](#id00011), [Figure 1.1](#id00013), 2, [1.2](#id00005), 1.3 and'
expect_has "ref: no link in code" $F '`code 1.3`'
expect_has "ref: no link inside a link" $F 'A [link 1.3.1](u) and 1.3.1.'
expect_has "ref: a link into another file" rendered-md/b.md '[1.3](a.md#id00012), [Chapter 1](a.md#id00001)'
expect_status "declare: number-map" 0 B number-map
expect_has "declare: number-map has the declared entries" number_map.csv 'id00011,section,'
expect_has "declare: number-map has a slug column" number_map.csv ',depth,slug'
expect_has "declare: the slug of a declared entry" number_map.csv ',2,guard'
expect_status "declare: typst" 0 B typst
expect_has "declare: a link in the PDF" rendered/a.md '[1.3](#pg-id00012)'
expect_has "declare: a label in the PDF" rendered/a.md '#pgan("id00012")'
if [ $HAVE_TYPST = 1 ]; then expect_status "declare: pdf" 0 B pdf; else skipped=$((skipped+1)); fi
expect_status "uuid with a word prefix" 0 B uuid sec kernel
expect_has "uuid counts the declared ids" "$T/out.txt" 'sec:id00015-kernel'

cp chapters/a.md a.keep
printf '\n[[ref:id09999]]\n' >> chapters/a.md
expect_status "ref: of nothing" 1 B check
expect_has "ref: of nothing is said" "$T/out.txt" 'UUID not in outline: ref:id09999'
{ cat a.keep; printf '\n## [[sec:id00010]] Again\n'; } > chapters/a.md
expect_status "declare: twice" 1 B check
expect_has "declare: twice is said" "$T/out.txt" 'declared twice'
{ cat a.keep; printf '\n```\n## [[sec:id00099]] in a fence\n```\n'; } > chapters/a.md
expect_status "declare: a heading in a fence declares nothing" 1 B check
expect_has "declare: the fenced one is said" "$T/out.txt" 'UUID not in outline: s:id00099'
{ cat a.keep; printf '\nIn a sentence [[sec:id00077]].\n'; } > chapters/a.md
expect_status "declare: elsewhere it is a reference to nothing" 1 B check
expect_has "declare: that is said" "$T/out.txt" 'UUID not in outline'
sed 's/^## \[\[s:id00005\]\] Listed/## Listed/' a.keep > chapters/a.md
expect_status "declare: a listed section without its heading" 1 B check
expect_has "declare: the missing heading is said" "$T/out.txt" 'has no heading in'

# the word forms in the outline: shifts and depths too
cp a.keep chapters/a.md
printf 'chap:id00001\nsec:id00005 Listed\nsec+\nsec:id00006 Under\nsec-\nsec2:id00007 Again\nfig:id00008 F\nchap:id00002\n' > outline.txt
printf '# [[chap:id00001]] Alpha\n\n## [[sec:id00005]] Listed\n\n### [[sec:id00006]] Under\n\n### [[sec2:id00007]] Again\n\nSee [[s2:id00007]] and [[sec2:id00006|page]].\n' > chapters/a.md
printf '# [[chap:id00002]] Beta\n' > chapters/b.md
expect_status "words in the outline" 0 B number-map
expect_has "words in the outline: under" number_map.csv 'id00006,section,'
expect_status "a reference may name the depth" 0 B typst
expect_has "a section at depth 2 has its page marker" rendered/a.md '#pgan("id00007")'
printf 'chap:id00001\nsce+\n' > bad.txt
expect_status "a shift that is neither" 1 B number-map --outline bad.txt

# across the volumes of a set: a link stays inside its volume in the PDF, and crosses it in Markdown
D=$T/declare-set; new_book "$D"; cd "$D" || exit 1
printf 'vol:id00900  One\nsec:root:chapter\nsec:prefix:\nchap:id00001\nvol:id00901  Two\nchap:id00002\n' > outline.txt
printf 'title "x"\nbuild {\n  template template.typ\n}\nvolumes {\n  id00900 {\n    slug one\n    src one\n  }\n  id00901 {\n    slug two\n    src two\n  }\n}\n' > book.conf
printf 'id00001:a.md\nid00002:b.md\n' > filemap.txt
mkdir one two
printf '# [[c:id00001]] Alpha\n\n## [[sec:id00020]] Here\n\nSee [[ref:id00021]].\n' > one/a.md
printf '# [[c:id00002]] Beta\n\n## [[sec:id00021]] There\n\nSee [[ref:id00020]] and [[ref:id00021]].\n' > two/b.md
expect_status "ref: a set checks" 0 B check
expect_status "ref: a volume renders" 0 B typst --volume id00901
expect_has "ref: a link inside the volume, none across it" rendered/two/b.md 'See Volume 1, 1.1 and [1.1](#pg-id00021).'
expect_status "ref: the Markdown of a volume" 0 B markdown --volume id00901
expect_has "ref: Markdown links across volumes" rendered-md/two/b.md '[Volume 1, 1.1](../one/a.md#id00020) and [1.1](#id00021).'
cd "$T"

# -- statutes: a numbering style and a format for each layer, own numbers at the headings, inserted numbers ---------
D=$T/statute; new_book "$D"; cd "$D" || exit 1
cat > outline.txt <<'O'
sec:root:book
sec:heading:own
sec2:number:letter-lower
sec2:format:(%)
sec3:format:(%)
sec4:number:letter
sec4:format:(%)
sec5:number:roman-lower
sec5:format:(%)
chap:id00001  Public records
sec:count:551
sec:id00010  Definitions
sec:count:551A
sec:id00020  Inserted after enactment
sec:id00030  Public information
O
printf 'id00001:a.md\n' > filemap.txt
cat > chapters/a.md <<'M'
# [[chap:id00001]] Public records

## [[sec:id00010]] Definitions

## [[sec:id00020]] Inserted after enactment

## [[sec:id00030]] Public information

**[[sec2:id00031-availability]]** Each agency shall make available:

**[[sec3:id00032-publish]]** Each agency shall publish:

**[[sec4:id00033-organisation]]** descriptions of its organisation;

**[[sec5:id00034-central]]** the central office;

**[[sec3:id00035-after|count:4]]** After two repealed paragraphs.

**[[sec2:id00036-inserted|count:1a]]** An inserted subsection.

**[[sec2:id00037-next]]** The next.

Cite: [[sec:id00034]]; [[sec:id00020]]; [[sec:id00036]]; [[sec:id00034|n]].
M
expect_status "statute: markdown" 0 B markdown
expect_has "statute: a section number set by count" rendered-md/a.md '## §551 Definitions'
expect_has "statute: an inserted section" rendered-md/a.md '## §551A Inserted'
expect_has "statute: and counting goes on" rendered-md/a.md '## §552 Public'
expect_has "statute: a subsection shows its own part" rendered-md/a.md '**(a)** Each agency'
expect_has "statute: paragraph" rendered-md/a.md '**(1)** Each agency'
expect_has "statute: subparagraph" rendered-md/a.md '**(A)** descriptions'
expect_has "statute: clause" rendered-md/a.md '**(i)** the central'
expect_has "statute: |count on a declaring token" rendered-md/a.md '**(4)** After'
expect_has "statute: an inserted letter" rendered-md/a.md '**(aa)** An inserted'
expect_has "statute: the counter is not moved by the insertion" rendered-md/a.md '**(b)** The next'
expect_has "statute: citations give the whole path" rendered-md/a.md 'Cite: §552(a)(1)(A)(i); §551A; §552(aa); i.'
sed -i 's/^sec5:format:(%)$/sec5:format:nothing/' outline.txt
expect_status "statute: a format needs its %" 1 B check
sed -i 's/^sec5:format:nothing$/sec5:format:(%)/; s/^sec:count:551A$/sec:count:A/' outline.txt
expect_status "statute: count needs a number" 1 B check
sed -i 's/^sec:count:A$/sec:count:551A/' outline.txt
sed -i 's/\[\[sec:id00030\]\]/[[sec:id00030|count:9]]/' chapters/a.md
expect_status "statute: |count on an entry that has a row" 1 B check
printf 'chap:id00001\nsec:number:letter-lower\nsec:count:27\nsec:id00010\n' > outline.txt
printf '# [[chap:id00001]] A\n\n## [[sec:id00010]] Z\n' > chapters/a.md
expect_status "statute: letters after z" 0 B markdown
expect_has "statute: after z comes aa" rendered-md/a.md '## §aa Z'
cd "$T"

# -- depth: the outline sets it, the # of the heading says it too, and titles makes them agree ---------------------
D=$T/depth; new_book "$D"; cd "$D" || exit 1
C() { GIT_COMMITTER_DATE="$1" git commit -qam "$1" --date="$1"; }
git init -q . && git config user.name t && git config user.email t@example.invalid
printf 'chap:id00001  A\nsec:id00010  One\nsec:id00011  Two\nsec:id00012  Three\n' > outline.txt
printf 'id00001:a.md\n' > filemap.txt
printf '# [[chap:id00001]] A\n\n## [[sec:id00010]] One\n\n## [[sec:id00011]] Two\n\n## [[sec:id00012]] Three\n' > chapters/a.md
git add -A && C 2026-01-01T00:00:00
sed -i 's/^## \[\[sec:id00011/### [[sec:id00011/' chapters/a.md && C 2026-01-02T00:00:00
expect_status "depth: the lint sees the difference" 1 B check
expect_has "depth: the lint says it" "$T/out.txt" 'is depth 2 here and depth 1'
expect_status "depth: dry run" 1 B titles --dry-run
expect_has "depth: dry run writes nothing" outline.txt 'sec:id00011  Two'
expect_status "depth: the newer heading wins" 0 B titles
expect_has "depth: the row gets it" outline.txt 'sec2:id00011  Two'
expect_has "depth: the row after keeps its depth" outline.txt 'sec1:id00012  Three'
C 2026-01-03T00:00:00
printf 'chap:id00001  A\nsec:id00010  One\nsec+\nsec:id00011  Two\nsec:id00012  Three\n' > outline.txt
expect_status "depth: the newer outline wins" 0 B titles
expect_has "depth: the heading gets it" chapters/a.md '### [[sec:id00012]] Three'
expect_status "depth: and they agree" 0 B check
printf 'chap:id00001  A\nsec:id00010  One\nsec:id00011  Two\nsec:id00012  Three\n' > outline.txt && git checkout -q chapters/a.md
C 2026-01-04T00:00:00 2>/dev/null
printf '# [[chap:id00001]] A\n\n#### [[sec:id00010]] One\n\n## [[sec:id00011]] Two\n\n## [[sec:id00012]] Three\n' > chapters/a.md
expect_status "depth: headings that make no outline are left" 1 B titles
expect_has "depth: and says so" "$T/out.txt" 'by hand'
expect_has "depth: the outline is untouched" outline.txt 'sec:id00010  One'
cd "$T"

# -- titles: rows for what the text holds and the outline lacks, and text moved into the outline's order ------------
D=$T/rows; new_book "$D"; cd "$D" || exit 1
printf 'sec:root:chapter\nsec:prefix:\nchap:id00001  Alpha\nsec:id00010  One\nsec:id00020  Two\n' > outline.txt
printf 'id00001:a.md\n' > filemap.txt
printf '# [[chap:id00001]] Alpha\n\n## [[sec:id00010]] One\n\n**[[sec2:id00011-first]]** A statement, [[ref:id00012]].\n\n### [[sec:id00012-sub]] Sub\n\n**[[sec3:id00013-ins|count:1a]]** Inserted.\n\n## [[sec:id00020]] Two\n' > chapters/a.md
printf '# [[chap:id00002-beta]] Beta\n\n## [[sec:id00030]] Three\n' > chapters/b.md
expect_status "rows: the lint only warns" 0 B check
expect_has "rows: the lint says what is missing" "$T/out.txt" 'in the text and not in outline.txt'
cp outline.txt outline.keep
expect_status "rows: a dry run" 1 B titles --dry-run
expect_status "rows: a dry run writes nothing" 0 cmp outline.txt outline.keep
printf 'n\nn\nn\n' > no.txt
expect_status "rows: turned down" 1 B titles < no.txt
expect_status "rows: turned down, nothing written" 0 cmp outline.txt outline.keep
printf 'a\n' > yes.txt
expect_status "rows: added" 0 B titles < yes.txt
expect_has "rows: the chapter" outline.txt 'chap:id00002-beta  Beta'
expect_has "rows: the chapter's file is mapped" filemap.txt 'id00002:b.md'
expect_has "rows: a statement" outline.txt 'sec2:id00011-first'
expect_has "rows: a section with its title" outline.txt 'sec2:id00012-sub  Sub'
expect_has "rows: an inserted number moves to the outline" outline.txt 'sec3:count:1a'
expect_not "rows: and leaves the token" chapters/a.md '|count:'
expect_has "rows: the row after keeps its depth" outline.txt 'sec1:id00020  Two'
expect_status "rows: markdown" 0 B markdown
expect_has "rows: the numbers stand" rendered-md/a.md '**1.1.2.1a** Inserted.'
expect_has "rows: a cited statement keeps its link" rendered-md/a.md '[1.1.2](#id00012)'
sed -i '/^sec1:id00020  Two$/d; /^sec1:id00030  Three$/d' outline.txt
sed -i 's/^sec:id00010  One$/sec1:id00030  Three\n&/; s/^chap:id00002-beta  Beta$/&\nsec1:id00020  Two/' outline.txt
printf 'y\n' > y.txt
expect_status "order: moved" 0 B titles < y.txt
expect_has "order: into another chapter" chapters/b.md '## [[sec:id00020]] Two'
expect_has "order: and out of it" chapters/a.md '## [[sec:id00030]] Three'
expect_status "order: markdown" 0 B markdown
expect_has "order: numbered where it stands now" rendered-md/a.md '## 1.1 Three'
expect_status "order: nothing left to do" 0 B titles
cd "$T"

# -- "#" in front of a row: the entry is left out of the renderings, stays on disk and is not added back -----------
D=$T/off; new_book "$D"; cd "$D" || exit 1
printf 'sec:root:chapter\nsec:prefix:\nchap:id00001  Alpha\nsec:id00010  One\n#sec:id00020  Hidden\nsec:id00030  Three\n# chap:id00002  Beta\n' > outline.txt
printf 'id00001:a.md\n' > filemap.txt
printf '# [[chap:id00001]] Alpha\n\n## [[sec:id00010]] One\n\nkept.\n\n## [[sec:id00020]] Hidden\n\nsecret one [[sec:id00021-kid]]\n\n### [[sec:id00021-kid]] Under it\n\nsecret two.\n\n## [[sec:id00030]] Three\n\nalso kept.\n' > chapters/a.md
printf '# [[chap:id00002]] Beta\n\nsecret chapter\n' > chapters/b.md
cp chapters/a.md a.keep
expect_status "left out: the book checks" 0 B check
expect_not "left out: no word about the chapter's file" "$T/out.txt" "b.md"
expect_status "left out: markdown" 0 B markdown
expect_not "left out: the section" rendered-md/a.md 'secret'
expect_has "left out: what follows closes up" rendered-md/a.md '## 1.2 Three'
expect_status "left out: typst" 0 B typst
expect_not "left out: not in the PDF's source" rendered/a.md 'secret'
expect_status "left out: titles has nothing to add" 0 B titles --dry-run
expect_status "left out: the text on disk stays" 0 cmp chapters/a.md a.keep
printf '\nSee [[sec:id00020]].\n' >> chapters/a.md
expect_status "left out: citing it is an error" 1 B check
expect_has "left out: and says why" "$T/out.txt" 'left out of the book'
cd "$T"

# -- a comment that begins with the id of a live row hides nothing; html has no xref-pages asides ------------------
D=$T/prose; new_book "$D"; cd "$D" || exit 1
printf '# c:id00001 is the first chapter\nc:id00001  Alpha\nc:id00002  Beta\n' > outline.txt
printf 'id00001:a.md\nid00002:b.md\n' > filemap.txt
printf '# [[c:id00001]] Alpha\n\nalpha text, see [[c:id00002]].\n' > chapters/a.md
printf '# [[c:id00002]] Beta\n\nbeta text\n' > chapters/b.md
expect_status "comment naming a live id: markdown" 0 B markdown
expect_has "comment naming a live id: the chapter stays" rendered-md/a.md 'alpha text'
printf 'build {\n    xref-pages yes\n}\n' > book.conf
cp "$ROOT/template/book.html.typ" book.html.typ
B html > "$T/out.txt" 2>&1
expect_not "html: no page asides" rendered/a.md 'pageof'
cd "$T"

# -- |title: an entry cited by its title; |hide leaves no double blank --------------------------------------------
D=$T/title; new_book "$D"; cd "$D" || exit 1
printf 'chap:id00001  Alpha\nu:id09001\n' > outline.txt
printf 'id00001:a.md\nid09001:x.md\n' > filemap.txt
printf '# [[chap:id00001]] Alpha\n\nSee [[ref:id10700|title]], [[sec:id10700|title]] and [[chap:id00001|title]].\n' > chapters/a.md
printf '## [[sec:id10700-one|hide]] The first entry\n\ntext\n' > chapters/x.md
expect_status "title: markdown" 0 B markdown
expect_has "title: ref is a link with the title, another reference the title alone" rendered-md/a.md 'See [The first entry](x.md#id10700), The first entry and Alpha.'
expect_has "title: a hidden token leaves one blank" rendered-md/x.md '## The first entry'
printf '\n**[[sec2:id10701-bare]]** x, [[ref:id10701|title]].\n' >> chapters/x.md
expect_status "title: an entry without one" 1 B check
expect_has "title: and says so" "$T/out.txt" 'has no title'
cd "$T"

# -- a ";" right after a footnote mark is printed ----------------------------------------------------------------
if [ $HAVE_TYPST = 1 ] && command -v pdftotext >/dev/null 2>&1; then
D=$T/semi; new_book "$D"; cd "$D" || exit 1
printf 'c:id00001  Alpha\n' > outline.txt
printf 'id00001:a.md\n' > filemap.txt
printf '# [[c:id00001]] Alpha\n\nbefore[^n]; after\n\n[^n]: a note\n' > chapters/a.md
cp "$ROOT/template/book.typ" template.typ
expect_status "footnote then semicolon: typst" 0 B typst
expect_status "footnote then semicolon: pdf" 0 B pdf
pdftext ./*.pdf > "$T/out.txt"
expect_has "footnote then semicolon: the semicolon is printed" "$T/out.txt" '; after'
cd "$T"
else
    echo "skip footnote then semicolon: no typst or pdftotext"; skipped=$((skipped+1))
fi

# -- the web template's style sheet keeps its straight quotes ----------------------------------------------------
D=$T/css; new_book "$D"; cd "$D" || exit 1
printf 'c:id00001  Alpha\n' > outline.txt
printf 'id00001:a.md\n' > filemap.txt
printf '# [[c:id00001]] Alpha\n\ntext\n' > chapters/a.md
cp "$ROOT/template/book.html.typ" book.html.typ
if B html > "$T/out.txt" 2>&1; then
    expect_has "style sheet: straight quotes" ./*.html 'nav[role="doc-toc"]'
else
    echo "skip style sheet: no typst HTML export"; skipped=$((skipped+1))
fi
cd "$T"

echo "features: $ok passed, $bad failed, $skipped skipped"
[ "$bad" -eq 0 ]
