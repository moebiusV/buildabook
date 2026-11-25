<!-- {% raw %} -->
# The Outline Language

The outline file (`outline.txt`) is a plain-text file where each line is a
**content entry**, a **directive**, a **comment**, or blank. Content entries
define the document structure; their order in the file is the order of the
book. Directives set rendering state that applies to subsequent content
entries of the same prefix.

**First, the UUID.** Every entry carries a UUID, written `idNNNNN` (five
digits). The UUID is a name, not a number:
its digits carry no order and no count. `c:id00042` does not mean "chapter 42";
it means "the chapter named `id00042`". The number a chapter renders with
(Chapter 1, Chapter 2, and so on) is computed from the entry's position in
this file and has nothing to do with its UUID. A chapter named `c:id00042` can
render as "Chapter 1" if it sits first in the outline. When you write a
cross-reference, write the UUID (`{{c:id00042}}`); the number is filled in at
build time.

**Design intent.** UUIDs are pure identity: they are never renumbered, and
nothing may be inferred from their digits. All numbering (Chapter 3,
Warrant 42, Title I, Appendix B, §2) is computed from row position at build
time. To insert, delete, or reorder anything, edit `outline.txt`; every
number and every cross-reference in the prose updates on the next build.
Titles can change freely; content stays attached to the UUID.

**Authority.** If it is not in the outline, it is not in the book. Order is
determined by outline row position and nothing else. Filenames carry no
structural meaning.

---

## Line format

```
prefix:uuid<whitespace>title        content entry
prefix:name:value                   directive
```

On every line the final field is greedy to end of line: a content entry's
title and a directive's value both run to EOL, so labels may contain spaces.
There is no trailing-comment syntax. Lines whose first non-blank character
is `#` are comments; blank lines are ignored.

---

## Content entries

```
prefix:uuid<whitespace>title
```

The prefix is a single letter determining the structural kind:

| Prefix | Kind | Renders as | Default label | Default numbering |
|---|---|---|---|---|
| `c` | chapter | "Chapter N" | `Chapter` | `arabic` |
| `p` | part | "Part III" | `Part` | `roman` |
| `a` | appendix | "Appendix A" | `Appendix` | `letter` |
| `d` | division | unnumbered | — | — |
| `n` | front matter | unnumbered | — | — |
| `u` | unlisted | unnumbered | — | — |
| `s` | section | "§N", nested "§N.M.Y" | — | `arabic` |

**UUID.** Five digits. Unique across the
outline. A UUID is opaque identity: its digits are immaterial to rendering.

**Title.** Display text. Do not bake the computed designation into the title
(write `Angelic Governance and Guidance`, not `Warrant 1 — Angelic
Governance and Guidance`); the label and number are the machinery's job.

**Sections** (`s`) are children of the nearest preceding chapter or division.
The section counter resets at each chapter/division boundary. Sections are
typically inline headings within the parent's source file, not files of their
own.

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
down to it, starting after the nearest labelled ancestor. `{{s:id01102}}` renders that display, and `|n` gives
the depth's own number. When an outline has nested sections, `number_map.csv` gains a `depth` column at the end.
See DESIGN-NESTING.md.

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

Six keywords: `label`, `number`, `count`, `default`, `none` and, for sections, `root`.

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

**`root`** (sections only) says where the path of a section begins. `s:root:chapter` makes it begin with the number of
the chapter, so that the sections after it read `§3.1`, `§3.2` (and `§3.1.1` one layer down), `s:root:section`
(the default) starts the path at the section's own counter (`§1`, `§1.1`). A `s:count:1` before the first of
them restarts their numbers, and a `s:count:N` after them lets the sections that follow go on from where they
were. A book that used the old `k:` sub-entries is moved with `tools/k2s.py`; its PDF is byte for byte the same.

**`default`** resets a property to the kind default:

```
c:default:label       → label back to "Chapter" (or "Part", "Appendix")
c:default:number      → style back to the kind default
c:default:count       → next entry numbered 1
s:default:root        → the path of a section begins at its own counter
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

Source files use `{{token}}` for cross-references, resolved at build time. A
reference renders using the regime in force at the target's position in the
outline, so `{{c:id00042}}` renders "Chapter 42" if UUID id00042 sits in a
`Chapter` regime and "Warrant 42" if it sits after `c:label:Warrant`.

```
{{c:id00042}}           → "Chapter 42" / "Warrant 42" (regime at target)
{{c:id00042|n}}         → "42" (number only)
{{c:id00042|s}}         → "Ch 42" / "Wt 42" (short label at target)
{{p:id00100}}           → "Part I" / "Title I"
{{a:id00200}}           → "Appendix A"
{{s:id00300}}           → "§3"
{{cc:id00001,00002}}    → "Chapters 1 and 2" / "Warrants 1 and 2"
{{cc:...|sort}}       → same, sorted by number
{{d:id02000}}           → the division's title
{{toc}}               → the generated Table of Contents
```

The prefix in a token is redundant with the UUID's kind, deliberately: a
mismatch is a build error, so the prefix is a checksum against typo'd UUIDs.
A reference never renders as empty text; unlabeled, unnumbered targets fall
back to their title.

### Page references

Page numbers are never written by hand:

```
{{c:id10042|page}}      → the page where that entry begins
{{page:id10042}}        → same, addressed by bare UUID
{{anchor:id90001}}      → an invisible anchor at this spot in the prose
{{page:id90001}}        → the page that anchor landed on
```

Page refs compile to native Typst `locate()` lookups: one document, one pass,
always exact.

---

## Errors and the file map

buildabook maps outline entries to source files by reading each `.md` file's
first `# ` heading and matching the full token (`c:id00001`) against it. The
build fails before writing anything if a source file's heading matches no
outline token, if a heading matches two tokens, if two files claim one token,
or if the outline is malformed (duplicate UUID, unknown prefix, unknown
directive value, non-integer count, a line that parses as neither entry nor
directive).

An outline entry with no matching source file is a warning, not an error: the
entry produces no pages yet. Unresolvable `{{tokens}}` in prose are reported
with file and line, rendered as `{{ERROR:...}}`, and fail the build.

---

## The template

buildabook ships a default Typst template (`template/book.typ`). A book may
override it, but the engine requires this coupling contract of any template:

* define `book-title`, `running-title`, `fm-pages`, and `body-pages`
* define `chapter(path, token, part, toc)`
* define `pgan(id)` and `pageof(id)`
* import cmarker

The template owns front matter and TOC styling; the engine injects the
metadata bindings and the `#chapter(...)` calls.  A template with front-matter
(`n`) entries places a `// {{FRONT-MATTER}}` marker on its own line after the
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
every `{{c:id10002}}` in the prose follows automatically.

---

## Build pipeline

```
chapters/*.md + outline.txt + filemap.txt
      │
buildabook typst   resolves every {{token}} → rendered/*.md + rendered/book.typ
      │
typst compile rendered/book.typ   →   the PDF
```

One source, one document, one pass. `buildabook number-map` writes a CSV of
every entry's UUID, kind, title, snapshotted regime, computed number, and
rendered designation.

---

## README sidecars

`buildabook readme` rebuilds `README.md` from two sources:

* **`DESCRIPTION.md`** — the book header: `Title`, `Tagline`, and
  `Creation-Date` front matter, then a blank line, then the intro prose.
* **`<chapter>.md.desc`** — one per chapter source, `Key: value` lines:

```
Title: Chapter 1: Intelligence Needs Bodies
Creation-Date: 2026-07-03
Last-Modified: 2026-10-04
Output-Formats:
Tagline: A brain without a body is a brain without an error-correction mechanism.
```

The dates are self-contained; `git commit dates are authoritative` for the
initial population.  A chapter whose `.desc` is missing is skipped and noted on
standard error, never an error.

<!-- {% endraw %} -->
