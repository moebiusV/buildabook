#!/bin/sh
# features.sh -- end-to-end tests of the book-level features: the exit status of every stage (EXIT STATUS in
# buildabook(1)), the plain Markdown copy, the {{ }} escape and the literal-code option, the order of the
# sections, figures, and two volumes that cite each other (sections, statement-level sections, pages).
# Run by `make check`.  BUILDABOOK names the program (default ./buildabook).  Needs typst for the PDF tests
# (they are counted as skipped, and said so, when typst is missing).
BUILDABOOK=${BUILDABOOK:-./buildabook}
case $BUILDABOOK in /*) ;; *) BUILDABOOK=$PWD/$BUILDABOOK ;; esac
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(dirname "$HERE")
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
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
printf '# {{c:id00001}} Alpha\n\nSee {{c:id00002}}.\n' > chapters/a.md
printf '# {{c:id00002}} Beta\n' > chapters/b.md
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
printf '# {{c:id00001}} Alpha\n\nSee {{c:id09999}}.\n' > chapters/a.md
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
	printf '# {{c:id00001}} Alpha\n\nSee {{c:id00002}}.\n' > chapters/a.md; printf '# {{c:id00002}} Beta\n' > chapters/b.md
	expect_status "the whole build ok (no cover is only skipped)" 0 B
	printf '# {{c:id00002}} Beta\n\n<!--raw-typst #nonexistentfunction() -->\n' > chapters/b.md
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
c:id00700  Appendix
s:root:chapter
s:id00701  App section
s:prefix:Section
s:id00702  Another
O
printf 'id00001:a.md\nid00700:b.md\n' > filemap.txt
cat > chapters/a.md <<'E'
# {{c:id00001}} Alpha

See {{s:id00102}}, {{s:id00701}}, {{s:id00702}}, {{f:id00300}}, {{f:id00300|n}}, page {{page:id00001}}.
{{anchor:id00500}}

## {{s:id00101}} One

| a | b |
|---|---|
| 1 | 2 |

**{{f:id00300}}.** A figure.

## {{s:id00102}} Two
E
printf '# {{c:id00700}} App\n\n## {{s:id00701}} X\n\n## {{s:id00702}} Y\n' > chapters/b.md
mkdir -p rendered; printf 'id00001,3\n' > rendered/pages.csv   # (only used by sets; a plain book has no page map)
B markdown >"$T/out.txt" 2>&1; st=$?
# a book without volumes has no page map: the page reference must fail the plain copy, clearly
if [ $st -eq 1 ] && grep -q "no page number is known" "$T/out.txt"; then pass; else fail "markdown: a page reference without a page map must fail" "$(cat "$T/out.txt")"; fi
sed -i 's/, page {{page:id00001}}//' chapters/a.md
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
# {{c:id00001}} Alpha

Prose \{{c:id00001}} and \\{{c:id00001}} and \\\{{c:id00001}}.

Inline `{{c:id00001}}` and ``a {{c:id00001}} b``.

```c
int a[2][2] = {{1,2},{3,4}};
```

~~~ada
X : T := (others => {{c:id00001}});
~~~
E
B markdown >"$T/out.txt" 2>&1; st=$?
if [ $st -eq 1 ] && grep -q "Invalid token" "$T/out.txt"; then pass; else fail "without literal-code a {{ in code is a token (and here an error)" "$(cat "$T/out.txt")"; fi
expect_status "markdown with --literal-code" 0 B markdown --literal-code
expect_has "escaped braces" rendered-md/a.md 'Prose {{c:id00001}} and \Chapter 1 and \{{c:id00001}}.'
expect_has "inline code kept" rendered-md/a.md 'Inline `{{c:id00001}}` and ``a {{c:id00001}} b``.'
expect_has "c code kept" rendered-md/a.md 'int a[2][2] = {{1,2},{3,4}};'
expect_has "ada code kept" rendered-md/a.md 'others => {{c:id00001}}'
printf 'title "x"\nbuild {\n  literal-code yes\n}\n' > book.conf
expect_status "literal-code in book.conf" 0 B markdown
# the escape works without the option too
printf '# {{c:id00001}} Alpha\n\nWrite \\{{c:id00001}}.\n\n```c\nx = \\{{1,2},{3,4}};\n```\n' > chapters/a.md
rm book.conf; B markdown >/dev/null 2>&1
expect_has "escape inside code without the option" rendered-md/a.md 'x = {{1,2},{3,4}};'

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
# {{c:id00001}} Alpha

Preamble.

## {{s:id00104}} Three

Third.

## {{s:id00101}} One

First.

## {{s:id00102}} Two

Second.

### {{s:id00103}} Two A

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
printf '# {{c:id00001}} Alpha\n\n## {{s:id00101}} One\n\nx\n\n## {{s:id00102}} Two\n' > chapters/a.md
B markdown >"$T/out.txt" 2>&1; expect_not "no warning when in order" "$T/out.txt" "warning"
# the same heading twice and out of order: cannot be moved, fails clearly
printf '# {{c:id00001}} Alpha\n\n## {{s:id00102}} Two\n\n## {{s:id00101}} One\n\n## {{s:id00102}} Two\n' > chapters/a.md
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
mkdir -p chapters; printf '# {{c:id00001}} One\n\nSee {{a:id00101}} and {{ a:id00102|n }}.\n' > chapters/a.md
expect_status "an a: row is an error" 1 B number-map
B number-map >"$T/out.txt" 2>&1; expect_has "the error says what to do" "$T/out.txt" "the a: kind is gone"
if command -v python3 >/dev/null 2>&1; then
	expect_status "a2c --check writes nothing" 0 python3 "$ROOT/tools/a2c.py" --check outline.txt chapters
	expect_has "a2c --check left the file" outline.txt "a:id00100"
	expect_status "a2c" 0 python3 "$ROOT/tools/a2c.py" outline.txt chapters
	expect_not "no a: rows are left" outline.txt "a:id"
	expect_has "the tokens are ported" chapters/a.md "See {{c:id00101}} and {{ c:id00102|n }}."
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
# {{c:id00001}} Alpha

Cites {{c:id00003}}, {{s:id00201}}, statement {{s:id00202}}, page {{page:id00202}} of {{v:id00910}}; local {{s:id00102}}, forced {{s:id00102|v}}, bare {{s:id00201|local}}.

## {{s:id00101}} First

Anchor here. {{anchor:id00500}}

<!--raw-typst #pagebreak()-->

## {{s:id00102}} Second

### {{s:id00103}} Nested
E
printf '<!--raw-typst #pagebreak()-->\n\n# {{c:id00002}} Beta\n\nPage {{c:id00003|page}} of {{v:id00910}}, named: {{c:id00910:id00003}}, {{toc:all}}\n' > vol1/chapters/a2.md
cat > vol2/chapters/b1.md <<'E'
# {{c:id00003}} Gamma

Cites {{c:id00001}}, {{s:id00102}}, statement-level {{s:id00103}}, page {{page:id00500}} of {{v:id00900}}, page {{c:id00002|page}}.

<!--raw-typst #pagebreak()-->

## {{s:id00201}} Cited

### {{s:id00202}} Statement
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
printf '# {{c:id00003}} Gamma\n\n{{c:id00900:id00003}}\n' > vol2/chapters/b1.md
expect_status "a token naming the wrong volume fails" 1 B typst
else skipped=$((skipped+17)); fi

echo "features: $ok passed, $bad failed, $skipped skipped"
[ "$bad" -eq 0 ]
