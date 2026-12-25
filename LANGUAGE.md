<!-- {% raw %} -->
# The Outline Language

The outline file (`outline.txt`) is a plain-text file where each line is a
**content entry**, a **directive**, a **comment**, or blank. Content entries
define the document structure; their order in the file is the order of the
book. Directives set rendering state that applies to subsequent content
entries of the same prefix.

**First, the UUID.** Every entry carries a UUID, written `idNNNNN` (five to nine
digits, with an optional slug). The UUID is a name, not a number:
its digits carry no order and no count. `c:id00042` does not mean "chapter 42";
it means "the chapter named `id00042`". The number a chapter renders with
(Chapter 1, Chapter 2, and so on) is computed from the entry's position in
this file and has nothing to do with its UUID. A chapter named `c:id00042` can
render as "Chapter 1" if it sits first in the outline. When you write a
cross-reference, write the UUID (`[[c:id00042]]`); the number is filled in at
build time.

**Design intent.** UUIDs are pure identity: they are never renumbered, and
nothing may be inferred from their digits. All numbering (Chapter 3,
Warrant 42, Title I, Appendix B, §2) is computed from row position at build
time. To insert, delete, or reorder anything, edit `outline.txt`; every
number and every cross-reference in the prose updates on the next build.
Titles can change freely (in the chapter heading); content stays attached to the UUID.

**Authority.** If it is not in the outline, it is not in the book. Order is
determined by outline row position and nothing else. Filenames carry no
structural meaning.

---

## Line format

```
prefix:uuid[-slug] [title]          content entry
prefix:name:value                   directive
```

On every line the final field is greedy to end of line: a content entry's
title and a directive's value both run to EOL, so labels may contain spaces.
There is no trailing-comment syntax. Lines whose first non-blank character
is `#` are comments; blank lines are ignored.

---

## Content entries

```
prefix:uuid[-slug] [title]
```

The prefix is a single letter determining the structural kind:

| Prefix | Kind | Renders as | Default label | Default numbering |
|---|---|---|---|---|
| `c` | chapter | "Chapter N" | `Chapter` | `arabic` |
| `p` | part | "Part III" | `Part` | `roman` |
| `d` | division | unnumbered | — | — |
| `n` | front matter | unnumbered | — | — |
| `u` | unlisted | unnumbered | — | — |
| `s` | section | "§N", nested "§N.M.Y" | — | `arabic` |
| `f` | figure | "Figure 5.1" | `Figure` | `arabic` |
| `v` | volume | "Volume 2" | `Volume` | `arabic` |

**UUID.** `id` and five digits (up to nine). Unique across the outline. A UUID is opaque identity: its digits are
immaterial to rendering.

**Slug.** A UUID may carry a slug for the reader, lower-case letters and digits joined by single `-`:
`c:id00042-memory-model`, `[[s:id01101-arena-layout|cf]]`.  The identity is `idNNNNN` alone: the file map,
`number_map.csv`, labels and anchors use it without the slug, two slugs of one id are a duplicate, and a reference
whose slug is not the outline's resolves with a warning.  `buildabook uuid s arena-layout` prints a new one.

**Title.** The title of a chapter or a section is what stands in its heading in the chapter text, beside its token:
`# [[c:id00042]] How Memory Works`, `## [[s:id01101]] Laying Out the Arena`.  The table of contents, references,
`number_map.csv` and `README.md` take it from there.  The title written in the outline is optional: a working note,
used while there is no file, or when the heading has nothing beside the token.  An entry that
has both, and different, stops the build (`--force` builds with the heading's); `buildabook titles` makes them agree,
taking the newer by git history and asking when that cannot say.

Display text. Do not bake the computed designation into the title
(write `Angelic Governance and Guidance`, not `Warrant 1 — Angelic
Governance and Guidance`); the label and number are the machinery's job.

**Sections** (`s`) are children of the nearest preceding unit: a chapter (an appendix is a chapter), a part, a division, a
front-matter or an unlisted entry. The section counters restart at each of them. Sections are
typically inline headings within the parent's source file, not files of their
own. A part is a parent like a chapter, and so is a chapter written as an appendix: with `s:root:chapter` (below) the path of its sections
begins with its own number or letter, `§A.1`, `§A.1.2`, `§I.1`.

**Nested sections.** A section may have subsections, to nine layers. The digit after the `s` is the depth:
`s:` is `s1:`, `s2:` a subsection, `s3:` a subsubsection.

```
c:id00001   First Chapter
s1:id01100  Alpha                 # §1
s2:id01101  Beta                  # §1.1
s2:id01102  Gamma                 # §1.2
s3:id01103  Delta                 # §1.2.1
s1:id01105  Zeta                  # §2
```

Moving a subsection up or down a layer is changing one digit. A section may be **at most one layer deeper than the
section before it** (the first section of a chapter is layer 1); going up any number of layers is free. A
deeper jump is an error that names the line: `outline.txt:3: section s:id01101 is depth 3 but the section
before it is depth 1`. Counters are kept for each depth; a new section restarts every depth below it, and a
new chapter, division, front-matter or unlisted entry restarts them all.

`s+` and `s-` (lines of their own, no UUID) go down or up one layer **without numbering anything**: a bare `s:`
entry takes the current layer, which starts at 1 in each chapter. `s+` needs a section at the current layer just
above it (so a layer is never skipped), and `s-` is an error at layer 1. An explicit `sN:` is checked by the same
rule and sets the current layer, so the two forms mix.

```
s1:id01100  Alpha                 # §1
s+
s:id01101   Beta                  # §1.1
s:id01102   Gamma                 # §1.2
s-
s:id01105   Zeta                  # §2
```

The directives take the depth the same way and are positional as always: `s:number:roman` sets every depth from
there on, `s2:number:letter` only depth 2 (`§1.A`), `s1:label:Article` with `s1:number:roman` gives `Article II`,
`s2:count:5` makes the next depth-2 section number 5. A depth with a label shows its label and its own number
(`Article II`); a depth without one shows `§` and the path of the numbers of the consecutive unlabelled depths
down to it, starting after the nearest labelled ancestor. `[[s:id01102]]` renders that display, and `|n` gives
the depth's own number. When an outline has nested sections, `number_map.csv` gains a `depth` column at the end.
See DESIGN-NESTING.md.

**The sign of a section.** An unlabelled section shows `§` before its path. The `prefix` directive changes it:
`s:prefix:Section` gives `Section 6.14.9`, `s:prefix:` (empty) gives `6.14.9`, `s2:prefix:¶` sets depth 2 only,
`s:default:prefix` puts `§` back. A prefix that ends in a letter, a digit or a dot is followed by a blank
(`Section 3.2`), any other (`§`, `¶`) is not. A section with a label (`s1:label:Article`) shows the label
and ignores the prefix. The token flag `|p` gives the path without any sign (`[[s:id01102|p]]` is `1.2`).

**Figures** (`f`) have a counter of their own and are numbered within their unit: the figures of chapter 5 are
"Figure 5.1", "Figure 5.2", the figures of appendix A "Figure A.1", and the counter restarts at each chapter,
appendix, part, division, front-matter or unlisted entry. `f:root:book` numbers them in sequence through the
whole book instead ("Figure 7"), `f:root:chapter` (the default) puts it back. The directives are the usual ones:
`f:label:Plate` (and `Plate|Pl` for the short form), `f:number:roman`, `f:count:10`, `f:default:label`.
`[[f:id00600]]` renders "Figure 5.1", `[[f:id00600|n]]` renders "5.1" (the number as shown, with its chapter),
`[[f:id00600|s]]` the short form ("Fig 5.1"), and `[[f:id00600|page]]` the page of the figure. A figure has no file
of its own; it is a row of the outline in the unit whose text holds the figure. The page of a figure is the page of
the first line of its chapter's text that begins with its token (`**[[f:id00600]].** The caption`); buildabook
plants an anchor at the end of that line. A figure before any chapter, appendix, part, division or front matter is an
error. Figures are not listed in the table of contents.

**Volumes** (`v`) are the volumes of a multi-book set; see Volumes below.

**Appendices are chapters.** There is no appendix kind: an appendix is a chapter with the label "Appendix", the
letter style and a counter of its own, and all three are directives of a chapter:

```
c:label:Appendix|App
c:number:letter
c:count:1
c:id03001   Possible improvements          # Appendix A
c:id03003   Glossary                       # Appendix B
```

A chapter that follows them puts the others back (`c:default:label`, `c:default:number`, `c:count:N`), as the
Part and Title examples below do. The sections of an appendix, `s:root:chapter` and `[[c:id03001]]` work as for any
chapter, and `[[cc:...]]` can list appendices. An old `a:` row or `[[a:...]]` token is an error that says so;
`tools/a2c.py OUTLINE SRC_DIR` ports a book (the rendered text is the same).

**Divisions** (`d`) are unnumbered structural markers (prologue, coda, end
papers). They appear in the TOC but render without label or number. A
cross-reference to a division renders its title.

**Front matter** (`n`) entries are unnumbered, TOC-listed, and rendered with
roman folios (`fm-pages`) before the body-page switch — prefaces, forewords,
introductions. A cross-reference to a front-matter entry renders its title.

**Unlisted** (`u`) entries are identical to divisions except never listed in
the TOC, for apparatus that should not announce itself.

---

## Directives

```
prefix:directive[:value]
```

Directives have no title. **Directives are positional**: each one changes the
state for entries of that prefix that appear after it in the file, until
changed by another directive. The state in force at an entry's position is
snapshotted onto that entry, so a cross-reference always renders with the
regime in force at the target's position.

Seven keywords: `label`, `number`, `count`, `default`, `none` and, for sections and figures, `root`, and, for
sections, `prefix`.

**`label`** sets the display label, and optionally a short form after `|`.

```
c:label:Warrant       → "Warrant 1", "Warrant 2", ...
c:label:Warrant|Wt    → "Warrant 1"; the short form renders "Wt 1"
c:label:Old Law       → "Old Law 1", "Old Law 2", ...
c:label:              → empty value: no label, renders as just "1"
```

Setting a label does not reset the counter. Start a new regime explicitly
with `count`:

```
c:label:Warrant
c:count:1
```

**`number`** sets the numbering style (`arab` is an alias for `arabic`).
Unknown styles are an error.

```
c:number:arabic       → 1, 2, 3, ...
c:number:roman        → I, II, III, ...
c:number:roman-lower  → i, ii, iii, ...
c:number:letter       → A, B, C, ...
c:number:none         → no number displayed
```

**`count`** sets the number of the next entry (one-shot; counting continues
from there). The value must be an integer.

**`root`** (sections and figures) says where the path begins. `s:root:chapter` (also written `s:root:unit`) makes
it begin with the number of the unit the entry is in (a chapter, an appendix or a part, in its own style: `3`,
`A`, `II`), so that the sections after it read `§3.1`, `§3.2` (and `§3.1.1` one layer down, `§A.1` in an appendix);
`s:root:section` (also `s:root:book`; the default for sections) starts the path at the section's own counter (`§1`,
`§1.1`). A division, front matter or unlisted entry has no number, so under one `root:chapter` adds nothing. For
figures `f:root:chapter` is the default and `f:root:book` numbers them in sequence. A `s:count:1` before the first of
them restarts their numbers, and a `s:count:N` after them lets the sections that follow go on from where they
were. A book that used the old `k:` sub-entries is moved with `tools/k2s.py`; its PDF is byte for byte the same.

**`prefix`** (sections only) is the sign before the path of an unlabelled section; see Sections above.

**`default`** resets a property to the kind default:

```
c:default:label       → label back to "Chapter" (or "Part")
c:default:number      → style back to the kind default
c:default:count       → next entry numbered 1
s:default:root        → the path of a section begins at its own counter
s:default:prefix      → the sign of a section is "§" again
c:default:title       → titles displayed again (undoes none:title)
d:default:toc         → entries listed in the TOC again (undoes none:toc)
```

**`none`** suppresses a property:

```
c:none:label          → no label (same effect as c:label:)
c:none:number         → no number (same as c:number:none)
c:none:title          → designation only, no title text
d:none:toc            → subsequent entries omitted from the TOC
```

`c:label:none` sets the label to the literal word "none" (a warning, because
it is almost always a mistake). The suppression forms are `c:none:label` or
`c:label:`.

---

## Cross-reference tokens

Source files use `[[token]]` for cross-references, resolved at build time. A
reference renders using the regime in force at the target's position in the
outline, so `[[c:id00042]]` renders "Chapter 42" if UUID id00042 sits in a
`Chapter` regime and "Warrant 42" if it sits after `c:label:Warrant`.

```
[[c:id00042]]           → "Chapter 42" / "Warrant 42" (regime at target)
[[c:id00042|n]]         → "42" (number only)
[[c:id00042|s]]         → "Ch 42" / "Wt 42" (short label at target)
[[p:id00100]]           → "Part I" / "Title I"
[[c:id00200]]           → "Appendix A" (a chapter under c:label:Appendix, c:number:letter)
[[s:id00300]]           → "§3"
[[s:id00300|p]]         → "3" (the path without the sign: "3.2.1")
[[f:id00600]]           → "Figure 5.1"; [[f:id00600|n]] → "5.1"
[[v:id00900]]           → "Volume 1" (volumes: see below)
[[cc:id00001,00002]]    → "Chapters 1 and 2" / "Warrants 1 and 2"
[[cc:...|sort]]       → same, sorted by number
[[d:id02000]]           → the division's title
[[toc]]               → the generated Table of Contents
```

The prefix in a token is redundant with the UUID's kind, deliberately: a
mismatch is a build error, so the prefix is a checksum against typo'd UUIDs.
A reference never renders as empty text; unlabeled, unnumbered targets fall
back to their title.

### Page references

Page numbers are never written by hand:

```
[[c:id10042|page]]      → the page where that entry begins
[[page:id10042]]        → same, addressed by bare UUID
[[anchor:id90001]]      → an invisible anchor at this spot in the prose
[[page:id90001]]        → the page that anchor landed on
```

**A reference with its page.** `[[c:id10042|cf]]` writes a see-also aside, `(cf. Chapter 7, page 83)`, and works for a
section (`(cf. §3, page 41)`), an appendix and any other entry; inside parentheses already it is `cf. Chapter 7, page 83`
with no second pair. The lead word is the `cf` of the `build` block of `book.conf` (`cf "see also"` gives `(see also
Chapter 7, page 83)`), the word before the number its `page-word` (`page-word "p."`; default `page`). The flags `|n` and
`|p` give fragments and ignore it; in the plain Markdown copy, which has no pages, the reference stays bare.

With `xref-pages yes` in the `build` block every plain reference (`[[c:id]]`, `[[s:id]]`, ...) in running prose carries
its page without a flag: `Chapter 7 (page 83)`, and `Chapter 7, page 83` inside parentheses. Not in headings, not a
chapter followed by its section (`Chapter 7 §3 (page 85)`: the section carries it), not a possessive (`[[c:id]]'s`), and
once to a paragraph for each target. `|pg` and `|pgi` ask for the same by hand.

Page refs compile to native Typst `locate()` lookups: one document, one pass,
always exact. (A page in another volume of a set is the number from that volume's page map; see Volumes.)

### What is a token

A token is `[[`, one of the words below, and `]]`: `[[` followed by `c:`, `s:` (`s2:` ...), `p:`, `d:`, `n:`, `u:`,
`v:`, `f:`, `cc:`, `page:`, `anchor:`, `ix:`, `fn:`, `bib:`, `cite:`, `notes:`, or the word `toc`, `toc:all`, `notes`,
`references` or `index`.  Anything else after `[[` is ordinary text and needs no escape: a Markdown link written
`[[see](url)]`, `[[1]]`, a Typst content block `#box[[x]]`.  Braces are ordinary text: the old doubled-brace form is
nothing to buildabook (see "From braces to brackets" below).  The grammar is `grammars/chapter_tokens.hbnf`, and
buildabook-chapter(5) says what it says.

A reference ends at the first `]]`.  The text of a footnote, a bibliography entry, an index marker or a citation may
end in `]` (`[[fn:see [1]]]`), and may run over several lines.

### Writing a token as text: the escape and code

A backslash before a token makes it text: `\[[c:id00042]]` is written as the characters `[[c:id00042]]` and nothing
is resolved.  A run of backslashes directly before a token is halved, and when the run is odd the token is then text
(`\\[[c:id00042]]` is a backslash and then the token's value, `\\\[[c:id00042]]` is a backslash and the
characters).  A backslash anywhere else is left alone, also before a `[[` that begins no token.

Tokens in code are resolved like any others, unless the book makes **code literal**: `literal-code yes` in the
`build` block of `book.conf` (or `--literal-code` on the command line).  Then there are no tokens in fenced code
blocks (three or more backticks or tildes, closed by as many of the same), in code spans (one to three backticks,
within a line), or in the raw text and math of Typst inside a `<!--raw-typst ...-->` comment; the
rest of such a comment is Typst markup and has its tokens.  An HTML comment is not code: its tokens are resolved
either way.  Indented code blocks are not recognised.

### From braces to brackets

Tokens were written in doubled braces until 0.1.0, which collides with Liquid when chapters are served by GitHub Pages.
`tools/migrate-tokens.py BOOK` shows what would change in a book, and `--write` changes it: the tokens, the escapes,
and the markers `// [[FRONT-MATTER]]` and `// [[HALF-TITLE]]` of a template.  Programs that write chapters have to
be changed by hand to write `[[`.

---
## Word prefixes, declared entries, linked references

Every prefix has a word form, here and in chapter text: `chap` (c), `part` (p), `sec` (s, `sec2` = `s2`), `fig` (f),
`div` (d), `front` (n), `unlisted` (u), `vol` (v).

A section, numbered statement or figure needs no row in the outline.  An id without one, standing where a heading's
token stands, declares it there, and it is numbered as if its row stood there:

```
## [[sec:id01101-memory-model]] Memory          a section
### [[sec:id01102-walk]] The walk               one layer down
**[[sec2:id01103-guard]]** The guard never ...  a numbered statement
![[[fig:id00600]]The arena](arena.svg)         a figure

See [[sec:id01103]], and [[ref:id01101]].
```

`[[ref:id]]` cites an entry of any kind and is a link to it.  `number_map.csv` lists declared entries with the
rest.  buildabook-chapter(5) has the rules.

## Section nesting: worked examples

Sections nest to nine layers.  The numbers shown are what buildabook prints.

### Depth written in the outline

```
outline.txt          the heading in the chapter               printed

sec:root:chapter
sec:prefix:
chap:id00001         # [[chap:id00001]] Memory                Chapter 1
sec:id00010          ## [[sec:id00010]] Arenas                1.1
sec2:id00011         ### [[sec:id00011]] Layout               1.1.1
sec2:id00012         ### [[sec:id00012]] Allocation           1.1.2
sec3:id00013         #### [[sec:id00013]] The fast path       1.1.2.1
sec4:id00014         ##### [[sec:id00014]] Its one branch     1.1.2.1.1
sec2:id00015         ### [[sec:id00015]] Release              1.1.3
sec1:id00016         ## [[sec:id00016]] Stacks                1.2
```

The last row says `sec1:`.  A bare `sec:` takes the layer in force (2 there) and would print 1.1.4.

### The same with up and down lines

```
sec:root:chapter
sec:prefix:
chap:id00001         Chapter 1
sec:id00010          1.1
sec+                 (down to layer 2)
sec:id00011          1.1.1
sec:id00012          1.1.2
sec+                 (layer 3)
sec:id00013          1.1.2.1
sec+                 (layer 4)
sec:id00014          1.1.2.1.1
sec-
sec-                 (back to layer 2)
sec:id00015          1.1.3
sec-                 (layer 1)
sec:id00016          1.2
```

For a section with a row the outline sets the depth; the number of `#` in its heading does not.

### Depth taken from the text

With only `chap:id00001` under the two directives, the chapter declares its own sections.  The heading level gives
the depth (`##` 1, `###` 2, `####` 3), a bold statement is 2, and a digit overrides either:

```
# [[chap:id00001]] Memory                                     Chapter 1
## [[sec:id00010-arenas]] Arenas                              1.1
**[[sec2:id00011-one-owner]]** An arena has one owner.        1.1.1
### [[sec:id00012-layout]] Layout                             1.1.2
**[[sec2:id00013-header]]** The header comes first.           1.1.3
**[[sec3:id00014-magic]]** The header begins with a number.   1.1.3.1
#### [[sec:id00015-guard]] Guard words                        1.1.3.2
### [[sec:id00016-release]] Release                           1.1.4
## [[sec:id00017-stacks]] Stacks                              1.2

[[sec:id00014]] is 1.1.3.1;  [[sec:id00016|n]] is 4
```

Statements and subsections of one depth share a counter, so the statement under Layout follows it (1.1.3) rather
than sitting inside it; write `sec3:` to put a statement inside.

### Both in one chapter

```
outline.txt                  the headings                          printed

sec:id00010 Arenas           ## [[sec:id00010]] Arenas             1.1
                             ### [[sec:id00011-layout]] Layout     1.1.1
                             ## [[sec:id00012-pools]] Pools        1.2
sec:id00020 Stacks           ## [[sec:id00020]] Stacks             1.3
```

A declared section has no row, so `sec+` and `sec-` lines do not reach it, and it does not move the layer of the
rows that follow.  Where the outline should control the depth, give the section a row.

### Depth in the outline and in the headings

The outline sets a listed section's depth, and its heading has one more `#` than the depth.  Where they differ the
build's lint fails and `buildabook titles` writes the one set later in git to the other (it asks when git cannot
tell), as for titles.

### Keeping outline and text together

`buildabook titles` also adds a row for anything the text holds and the outline lacks (it proposes the spot and
asks; no number changes), and moves a section's text when its row has been moved, even to another chapter.  The
build's lint reports what is missing.

To leave something out on purpose, put `#` in front of its row (`#sec:id00020  Title`, `# chap:id00002`): it is
skipped in the PDF, HTML and Markdown output, stays in your files, and is not proposed again.

## Statutes and other laws

Each layer takes a number style (`arabic`, `letter`, `letter-lower`, `roman`, `roman-lower`; after z comes aa),
a `format:` with `%` for the number, and `heading:own` to show "(a)" where the provision stands and the whole
chain where it is cited.  `count:` keeps the numbers of an amended law: `551A`, `12.1`, or a gap; on a declaring
token it is `|count:1a`.

```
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
```

```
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
```

prints §551, §551A, §552, then (a), (1), (A), (i), (4), (aa), (b); the citations are §552(a)(1)(A)(i), §551A,
§552(aa) and i.

## Volumes: one outline for a set of books

A set (an encyclopedia, a trilogy, the pdp64 manual and its annex) is **one outline with `v:` rows**. A `v:` row starts
a volume: everything after it, up to the next `v:` row, is in that volume.

```
v:id00900  The Manual
c:id00001  Introduction
s:id00101  Scope
c:id00002  Architecture
v:id00910  The Annex
c:id00003  Statements            # Chapter 1 of volume 2
s:id00201  Statement one
```

* A `v:` row has the label `Volume` and the number style `arabic` ("Volume 1"); `v:label:Tome` and `v:number:roman`
  work as for chapters, and `v:count:N` sets the number.
* The numbering of chapters, parts and appendices **restarts at each volume**: chapter 1 of volume 2 is "Chapter 1".
  (Entries are still identified by their UUIDs, which are unique over the whole set.)
* Once an outline has a `v:` row, every entry must be after one; a `v:` row is no parent of sections.
* An outline with no `v:` row is a plain book and builds as always.

**book.conf** names each volume's sources and slug in a `volumes` block (a path with a `/` is quoted):

```
volumes {
    id00900 { slug pdp64-manual  src "manual/chapters"  template "manual/template.typ" }
    id00910 { slug pdp64-annex   src "annex/chapters"   template "annex/template.typ" }
}
```

Keys: `slug` (names `<slug>.pdf`, `<slug>.html`, `<slug>-number_map.csv`, `rendered/<slug>/`; default the book's slug and
the volume's UUID), `src` (the directory of the chapter sources; default the book's `src`), `template`,
`html-template`, `cover-src`, `cover` (default `<slug>-cover.typ` and `<slug>-cover.pdf`), `description` and
`readme` (default `DESCRIPTION-<slug>.md`, `README-<slug>.md`). One `filemap.txt` covers the whole set (UUIDs are
unique across it); a filemap name without a `/` is looked up in the volume's `src`, so two volumes may have
chapter files of the same name.

**Tokens.** The UUID alone names the target, in whatever volume it is, so a reference is written as always. The
text it produces says the volume when the target is in another one:

```
[[c:id00003]]       in volume 1:  "Volume 2, Chapter 1";  in volume 2:  "Chapter 1"
[[s:id00201]]       in volume 1:  "Volume 2, §1";  statement-level sections too: "Volume 2, §1.1"
[[c:id00003|v]]     always with the volume: "Volume 2, Chapter 1", also inside volume 2
[[c:id00003|local]] never with the volume: "Chapter 1"
[[c:id00003|title]] the entry's title alone ([[ref:id00003|title]]: a link with it); an error if it has none
[[c:id00910:id00003]]  names the volume too (checked: an error if id00003 is not in volume id00910); always with it
[[v:id00910]]       "Volume 2";  [[v:id00910|n]] "2";  [[v:id00910|s]] "Vol 2"
[[page:id00202]]    the page of an id (chapter, section, anchor) in whatever volume: a bare number
[[c:id00003|page]]  the same for a chapter
[[toc]]             the contents of the volume being built;  [[toc:all]] the contents of every volume
```

The number-only forms `|n` and `|p` are fragments and never carry the volume, and a page is always a bare number
(write "page [[page:id00202]] of [[v:id00910]]").

**How the pages of another volume are known.** Pages exist only after Typst has set the other volume, so the build
is two passes, and it runs them for you. After a volume's PDF is compiled, buildabook reads the page of every chapter,
section and anchor of that volume from the compiled document (the generated `book.typ` of a volume ends with a block
that records them; `typst eval` or `typst query` reads it back) and writes them to `rendered/<slug>.pages.csv`.
The next typst stage of any volume reads the page maps of the others. `buildabook` (all stages) therefore builds
every volume's typst and PDF, and if any reference points into another volume's pages and a page map changed,
builds all the volumes again, until the maps are the same twice running (a reference such as "page 9" can move
the text by a line, so it can take a second round; five rounds without settling is an error). References to
chapters and sections need no second pass (they are numbers of the outline). On the first pass a page of
another volume that is not yet known is written `?`, with a warning that says so, which the following pass
replaces. Run on their own, the `typst` stage reads the page maps from the last PDF build, and the `pdf` stage writes them.

**Each volume its own files.** `buildabook typst` writes `rendered/<slug>/book.typ` and the chapters of each volume, and
a number map for each volume (`<slug>-number_map.csv`, its own entries only) beside the one of the whole set
(`number_map.csv`, with a `volume` column at the end); `pdf`, `html`, `cover` and `readme` do each volume
(its `<slug>.pdf`, the cover and its spine from that PDF, its README); `--volume SLUG-OR-UUID` does one. `check` checks every
volume, `markdown` writes each volume under `rendered-md/<slug>/`, and `uuid` takes the next free number over the sources of all.

### The title page of the set

A set has a page of its own, the title page of the whole work, from a `set` block in `book.conf` (separate from
the title, author and year of each volume's own template):

```
set {
    title    "The Demo Encyclopedia"
    subtitle "A set in three volumes"
    author   "A. Writer"
    year     2026
    contents chapters          # "volumes" (the default: the volumes and their titles) or "chapters" (and their chapters)
    half-title yes             # each volume starts with a half-title: the set's title, the volume and its title
    template "set.typ"         # optional; default book.set.typ beside book.conf if there is one, else the built-in default
    html-template "set.html.typ"   # optional; likewise book.set.html.typ
    slug demo                  # names demo.pdf and demo.html (default: the slug of the book)
}
```

`buildabook set` writes `rendered/set/book.typ` and compiles `<slug>.pdf`, the set title PDF; `buildabook set --with-html`
also compiles `<slug>.html` (Typst's HTML export), and the default build and `buildabook html` build them after the
volumes. The page and the contents are made from this block and the outline. The template is Typst; buildabook
writes these bindings above it: `set-title`, `set-subtitle`, `set-author`, `set-year` (strings), `set-contents`
(`"volumes"` or `"chapters"`) and `set-volumes`, an array with one dictionary for each volume: `number`, `label`
("Volume 2"), `title`, `pdf` (the file name of the volume's PDF) and `chapters`, an array of `(name, title)` pairs
(the chapters, parts, divisions and front matter that are in the table of contents). The default template is
`template/set.typ` (and `template/set.html.typ`); `buildabook set --print-set-template` and
`--print-set-html-template` print the built-in copies to start a template of your own from.

With `half-title yes` each volume's `book.typ` gets a page with the set's title and the volume before its first
chapter. A volume's own template can place it: a line `// [[HALF-TITLE]]` in the template is replaced by the half-title
page (as `// [[FRONT-MATTER]]` is replaced by the front-matter chapters).

### The index of a set

An index marker is a token in the text; it prints nothing and notes the page it stands on:

```
[[ix:fruit]]                   an entry
[[ix:fruit!apple]]             a sub-entry (up to three levels, joined with !)
[[ix:Zürich@Zurich]]           the text shown, then @ and the sort key
[[ix:pear|see:Fruit]]          an entry that only points: "pear, see Fruit"
[[ix:fruit|seealso:Cooking]]   adds "see also Cooking" to an entry
[[ix:sweetness|start]] ... [[ix:sweetness|end]]    a range of pages: 12-15
```

`[[index]]` prints the whole index where it is written: every marker of every volume, in the document order of the
set, collated by the sort key (the text shown without a key), case-insensitive and by bytes (no locale: the same on every
machine); entries with the same key are one entry, sub-entries are indented under their parent, there is a letter
heading for each initial (`#` for anything that is not a letter), and each entry lists its pages by volume: `apple, Vol 1: 2, 7;
Vol 2: 12`. The page numbers are exact: they are read from the page maps of the volumes (below), so the build is repeated
until they stop moving, as for references to pages of other volumes. The index is printed where the author puts
`[[index]]`, so the author chooses the volume; the usual place, as in an encyclopedia, is the last volume (the
notes-and-references volume of the next sections, or a volume of its own that holds only the index): the index
volume's own pages are after everything it lists, so its numbers settle in the second pass. In the plain Markdown copy
(`buildabook markdown`) there are no pages: an entry lists the volume and the section of each marker (`Vol 1 §2.1; Vol 2
Chapter 1`).

### Notes, citations and the bibliography

* **Footnotes** are written `[[fn:the text of the note]]` where the mark goes (no tokens inside the note, and no `]]`).
  The mark is a superscript number, numbered per chapter (the default) or per volume (`notes-numbering volume` in the
  `set` block). The notes of every volume are collected by `[[notes]]` (all of them, grouped by chapter: "Vol 1,
  Chapter 3 — Title", the notes numbered, each with the page of its mark) or `[[notes:id]]` (the notes of one chapter
  or one volume), in whatever volume the author writes it: the notes volume is the volume that holds this token. A
  note with no `[[notes]]` anywhere is a warning. In the Markdown copy the mark is `<sup>3</sup>` and the notes give the
  section instead of the page.
* **The bibliography** is declared once, anywhere (usually in the notes volume):
  `[[bib:knuth74 author=Knuth, Donald E.; title=Structured programming with go to statements; year=1974; place=New York;
  publisher=ACM; address=https://doi.org/10.1145/356635.356640]]` (fields separated by `;`, in any order: `author`
  (several with ` and `), `title`, `year`, `place`, `publisher`, `address`, `note`). The declaration prints nothing; a
  duplicate key or an unknown field is an error.
* **Citations** are `[[cite:knuth74]]`, `[[cite:knuth74,smith99]]` and `[[cite:knuth74|p:12]]` (a page of the work). The style
  is the `cite-style` of the `set` block: `author-year` (the default) writes `(Knuth 1974)`, `(Smith et al. 1999; Knuth
  1974a)` (two authors: `Smith and Doe`, more: `Smith et al.`; the same author and year for several entries get a, b, c in the
  order of the list) and `numbered` writes `[3]`, the place in the sorted list of references. A key nobody declared is an error.
* **`[[references]]`** prints the reference list, sorted by the surname of the first author, year and title, and
  after each entry where it is cited, like an encyclopedia's "cited on": `Cited on Vol 1: 3; Vol 2: 3.` (the volume
  and page of every citation; the sections in the Markdown copy). `[[references|cited]]` lists only the entries that are cited.

Index markers, notes, citations and the reference list need a set (a `v:` row in the outline: a one-volume set will do),
because their pages come from the page maps. They also work in the plain Markdown copy of a set.

---

## Plain Markdown: `buildabook markdown`

`buildabook markdown` resolves every token and writes plain Markdown, one file per chapter source, into
`rendered-md` (`--md-out DIR` or `markdown-out` in the `build` block; it will not write into the source directory). The
numbers are real (`Chapter 3`, `§A.1`, `Figure 5.1`, `Volume 2, Chapter 1`, a page number); there are **no page markers, no
`<!--raw-typst ...-->` comments (the ones the author wrote are taken out too, except inside code) and no table
splitting**, so the files can go to GitHub or any Markdown reader as they are. `[[anchor:id]]` writes nothing; `[[toc]]` is a
Markdown list. A page reference needs a page number: a set of volumes has its page maps from the PDF build, and
a book without volumes has none, so there a page reference is an error (make the book a one-volume set to
have page maps). Anything that does not resolve is an error and the exit status is 1.

---

## The order of the sections

A chapter's sections should stand in the text in the order of the outline. When the section tokens in the headings
of a source file (`## [[s:id00104]] Title`) are in a different order than the outline rows of that chapter,
buildabook **writes the output with the sections in outline order** and warns on standard error with the file, the
line of the first heading that is out of place, and both orders:

```
buildabook: warning: chapters/a.md:9: the sections stand in a different order than in the outline; the text has: §3 id00104, §1 id00101, ...; the outline has: §1 id00101, ...; the output has them in outline order
```

A section is its heading and what follows, up to the next section heading (so its subsections stay in the order the
outline gives them, each moved by itself, and a paragraph between two headings travels with the heading above
it); what comes before the first section heading stays on top. The source file is never changed.
Only headings (`##` to `######`) outside fenced code that hold an `[[s:` token of a section of that chapter count.
If the same section has two headings in a file that needs reordering, the move is ambiguous: that is an
error and nothing is moved. The check runs in `typst`, `html`, `markdown` and `check`.

---

## Errors and the file map

Without a `filemap.txt`, buildabook maps outline entries to source files by reading each `.md` file's
first `# ` heading and matching the full token (`c:id00001`, without any slug) against it. The
build fails before writing anything if a source file's heading matches no
outline token, if a heading matches two tokens, if two files claim one token,
or if the outline is malformed (duplicate UUID, unknown prefix, unknown
directive value, non-integer count, a line that parses as neither entry nor
directive).

An outline entry with no matching source file is a warning, not an error: the
entry produces no pages yet. Unresolvable `[[tokens]]` in prose are reported
with file and line, rendered as `[[ERROR:...]]` in the written file, and fail the stage (exit status 1; the exit
status of every stage is in buildabook(1)).

---

## Tables

A Markdown table is one table, however long. buildabook never cuts a table: not at a number of rows, and not in the
Markdown copy, where it is just a table. In the PDF the table breaks where the page ends: the template
(`template/book.typ`) sets the tables so that the header row is repeated at the top of each page (`table-repeat-header`,
a binding of the template, `true` by default: set it to `false` for no repeat) and a row is never cut in the middle
(`#set table.cell(breakable: false)`); Typst keeps the header from being left alone at the foot of a page. (Older
versions of buildabook cut a table every 40 rows, a rule inherited from the Python tool it replaced; and the shipped template
used cmarker 0.1.1, which does not read tables at all: it now uses 0.1.8, as the books that had a table did.)

The cut every 40 rows was a performance workaround ("Typst choked on 10,000-row tables"). It is not needed with the Typst
of today, and chopping the table in chunks does not help either; measured with typst 0.15.1 on one table of five columns
(some wide cells, some long cells) in a chapter of the shipped template:

| rows | pages | native, breakable table | the same table in chunks of 40, 200, 1000 rows |
|---|---|---|---|
| 500 | 100 | 0.7 s, 134 MB | |
| 2,000 | 476 | 2.1 s, 440 MB | |
| 10,000 | 2,351 | 9.7 s, 2.0 GB | 9.0 s, 8.6 s, 8.6 s; 2.1 GB, 2.06 GB, 2.0 GB |
| 50,000 | 12,766 | 53.5 s, 10 GB | |

The cost is linear in the pages (about 4 ms and 0.85 MB a page for this table, against 2.2 ms and 0.5 MB a page for
plain paragraphs), whatever the size of the table, so a table of 10,000 rows is ten seconds and two gigabytes of
Typst, and one of 50,000 rows is a minute and ten. Those are the figures of the Typst that compiles the volume; a
volume with such a table needs the memory for it.


## Size

The grammar and the engine are built for large works. An id is `id` followed by five to nine digits (so a set may have up to 999,999,999 entries
of every kind; existing five-digit ids are unchanged); a set has any number of volumes and a volume any number of
files; `--jobs N` builds N volumes at once. README.md has the measured figures of a synthetic set of 30 volumes, 60,000 articles and
a 540,000-entry index (`tests/scale.sh`), and the limits.

---

## The template

A book supplies its own Typst template; `template/book.typ` in the source is the one to copy (there is no built-in
default). The engine requires this coupling contract of any template:

* define `book-title`, `running-title`, `fm-pages`, and `body-pages`
* define `chapter(path, token, part, toc)`
* define `pgan(id)` and `pageof(id)`
* import cmarker

The template owns front matter and TOC styling; the engine injects the
metadata bindings and the `#chapter(...)` calls.  A template with front-matter
(`n`) entries places a `// [[FRONT-MATTER]]` marker on its own line after the
TOC and before the body-page switch (`#show: body-pages`); the engine replaces
that marker with the front-matter chapter calls.  Templates without front
matter simply omit the marker.

`buildabook html` takes a second template, `book.html.typ` (or `html-template`
in the `build` block of `book.conf`), through the same engine: the chapters and
tokens are resolved as for the PDF and the result is written to
`rendered/book-html.typ`.  Its contract is the part of the one above that applies
to a page: define `book-title`, `chapter(path, token, part, toc)`, `pgan(id)` and
`pageof(id)`, and import cmarker.  There are no pages in HTML, so `pageof` should
link to the anchor `pgan` plants rather than print a number.  Typst's HTML export
drops `align`, `pad`, `grid`, `line`, `v`, `pagebreak` and `set page` (with their
contents, for the first four), so the template builds the page with `html.elem`
and its own CSS.  The default is `template/book.html.typ`.  A chapter's heading gets
the id `ch-` plus its file name without `.md` (anything but letters, digits, `_` and
`-` turned into `-`); Typst writes a label as an id only when it is a plain identifier,
so the id cannot start with a digit.  `buildabook readme` links to the same ids.

---

## Example

```
# ── Frame: unlabeled parts; plain "Chapter N" chapters ──
p:none:label
p:none:number
p:id00100    The Frame of Things
c:id01001    The Hierarchy of Being
c:id01002    Israel Among the Nations
d:id03000    Prologue of Primal Warrants

# ── The ten books: Title I..X, Warrant 1..120 ──
p:label:Title
p:number:roman
p:count:1
p:id04000    God & The Celestial Hierarchy
c:label:Warrant|Wt
c:count:1
c:id10001    Angelic Governance and Guidance
c:id10002    Divine Judgment Executed by Celestial Beings
```

Inserting a new warrant between the first two is one line with a fresh UUID;
on the next build it renders as Warrant 2, the next becomes Warrant 3, and
every `[[c:id10002]]` in the prose follows automatically.

---

## Build pipeline

```
chapters/*.md + outline.txt + filemap.txt
      │
buildabook typst   resolves every [[token]] → rendered/*.md + rendered/book.typ
      │
typst compile rendered/book.typ   →   the PDF
```

One source, one document, one pass. `buildabook number-map` writes a CSV of
every entry's UUID, kind, title, snapshotted regime, computed number, and
rendered designation.

---

## README sidecars

`buildabook readme` rebuilds `README.md` from the outline, `DESCRIPTION.md` and the sidecars:

* **the outline and the filemap** say which documents the book has, in what order, and what each is called: the
  contents lines are `Outline.Heading` of each entry, the same designation `number_map.csv` and the table of contents
  use (`Chapter 1: Intelligence Needs Bodies`, `Appendix A: The Recovered Word`; a division or front-matter entry is
  its title).  Numbers, labels and letters therefore come from the outline's own settings (`c:label:Appendix|App`,
  `c:number:letter` ...), and are written nowhere else: change the directives and the README follows.
* **`DESCRIPTION.md`** — the book header: `Title`, `Tagline`, and
  `Creation-Date` front matter, then a blank line, then the intro prose.
* **`<chapter>.md.desc`** — one per chapter source, `Key: value` lines, for what an outline cannot know:

```
Creation-Date: 2026-07-03
Last-Modified: 2026-10-04
Tagline: A brain without a body is a brain without an error-correction mechanism.
```

A `Title:` line in the sidecar of a document of the outline is not used: if it differs from the outline's name it is
noted on standard error (and may be deleted).  A `.md` in the source directory with a sidecar that the outline does not
place (a jacket copy) is listed after the documents, under its sidecar's `Title:` (its file name when there is none).
With no outline the old way still holds: every sidecar is one entry, sorted by file name, under its own `Title:`.

The dates are self-contained; `git commit dates are authoritative` for the
initial population.  A document whose `.desc` is missing is listed without a tagline and dates and noted on standard
error; a file the outline does not place and that has none is skipped, never an error.  In a set of volumes `readme`
does each volume, from that volume's entries.

<!-- {% endraw %} -->
