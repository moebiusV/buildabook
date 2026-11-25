# Design: nested sections, layer shifts, and the layers above the chapter

Status (2026-11-25): written at the author's request.  IMPLEMENTED: the nested sections (`s1:` to `s9:`), the
one-layer rule, `s+` and `s-`, the numerals, labels and counts at every depth, the path display, the `depth`
column in `number_map.csv` (nested outlines only), `root:chapter`, the removal of `k` (ported with `tools/k2s.py`)
and the tests (`tests/nested.sh`); and, the same day, the author's decisions M1 to M11: the section prefix
(`s:prefix:`, with `|p`), appendices, parts and every other unit as parents of sections, the plain Markdown copy
(`buildabook markdown`), the exit status (0/1/2), the `\{{` escape and `literal-code`, the section order check, figures
(`f:`), and VOLUMES (the section "Volumes: as built" at the end).  Ordered Markdown lists need nothing (a plain `1.` list
numbers itself in Typst and on GitHub).  NOT YET: `|f`, the heading-level checks and the template styles for levels 4
to 6.

## Decisions (the author's own words, 2026-11-25) and what is still to work out

DECIDED: sections nest to any depth, numbered N.M.Y.X and so on ("sections with subsections and subsubsections,
like N.M.Y.X if we wanted").  Details: see below.

DECIDED: the depth of a section is written in the outline with one character, so that a subsection moves up or
down a level by changing that one character ("we can move a subsection up or down a level just by changing one
character in the outline"; the author likes the `s1:` `s2:` `s3:` form).

DECIDED: `s+` and `s-` go down or up one layer without numbering anything ("s+ s- to go up or down a layer
without actually numbering them"), because one should not jump more than one layer at a time.

DECIDED: everything that switches between Arabic and Roman numerals (and letters) continues to work, at every
depth.

DECIDED: parts are the "Books" inside a book (nothing new needed); volumes are the books of a multi-book set
(an encyclopedia, a trilogy) that can cross-reference each other.  Details: the section Parts, "Books" and volumes.

Details tbd are marked "details tbd".

## What exists today (so that nothing is lost)

* Entry kinds: `c` chapter, `p` part, `d` division (`a` appendix was dropped on 2026-11-25: an appendix is a chapter with `c:label:Appendix|App`, `c:number:letter`, `c:count:1`; `tools/a2c.py` ports a book), `n` front matter, `u` unlisted, `s` section
  ("§N", Arabic, resets at each chapter, division, front-matter or unlisted entry), `k` sub-entry ("§N.M" with
  N the chapter number and M the minor of the `idNNNNN.MINOR` UUID).
* Directives, positional, per prefix: `label` (with a short form after `|`), `number` (`arabic`, `roman`,
  `roman-lower`, `letter`, `none`), `count` (restart the counter, one shot), `default`, `none` (`none:title`,
  `none:toc`, `none:label`, `none:number`).
* Tokens in the prose: `{{s:id02104}}` renders "§3"; flags `|n` (number only), `|s` (short form), `|page`.
* `number_map.csv`, the audit of every number, and `check`.
* Parts exist and work: `p:label:Book` and `p:number:roman` give "Book I", "Book II".  There is one level of
  part.  Chapter numbers do NOT restart at a part (the counter is continuous; `c:count:1` restarts it by hand).
* Volumes do not exist.  The README says so: the book is one Typst document and splitting it is a Makefile
  matter.  anwealdaboc made `book_volume2.typ` by hand.

## Nested sections

### Syntax

```
s:id01100   Plain section          # depth 1, as today
s1:id01100  Same section           # depth 1, written out
s2:id01101  A subsection           # depth 2
s3:id01102  A subsubsection        # depth 3
```

* `s` with no digit is `s1`, so every existing outline is unchanged.
* The digit is the depth (1 to 9).  Moving a subsection from depth 2 to depth 3 is `s2:` to `s3:`.
* A bare `s` does not become `s0`; there is no depth 0 (the chapter is the parent).

### The one-layer rule

A section's depth may be at most one more than the depth of the entry before it in the same chapter (the first
section of a chapter is depth 1).  Going UP is free: `s3` followed by `s1` is fine.  Going DOWN more than one
layer is an error, reported with the line and the two depths, because it would skip a number that does not
exist ("section id01102 is depth 3 but the section before it is depth 1; add a depth-2 section or use s2").  This
is also what makes "change one character" safe: changing `s2` to `s4` is caught at once.

### Layer shifts: `s+` and `s-`

Two lines that number nothing and make no entry:

```
s1:id01100  Alpha                  # §1
s+                                 # go down one layer
s:id01101   Beta                   # §1.1   (a bare s takes the current layer)
s:id01102   Gamma                  # §1.2
s+
s:id01103   Delta                  # §1.2.1
s-                                 # up one layer
s:id01104   Epsilon                # §1.3
s-
s:id01105   Zeta                   # §2
```

* The current layer starts at 1 at each chapter, division, front-matter or unlisted entry.
* `s+` makes the current layer one deeper; it is an error unless a section at the current layer came just before
  (there must be something to go under).  `s-` makes it one shallower; it is an error at layer 1.  So a shift is
  never more than one layer, by construction.
* A bare `s:` takes the current layer.  An explicit `sN:` is allowed too, is checked against the one-layer rule,
  and SETS the current layer to N, so the two forms mix without surprises (and a block can be pasted from a file
  that uses the other form).
* Details tbd: whether the line is written `s+` or `s+:` to match the directive syntax; whether `s+`/`s-` may
  carry a count (`s++`) (the author prefers one at a time; not planned).

### Counters and restarts

* One counter for each depth.  A new section at depth d resets the counters of every depth greater than d.  A new
  chapter, division, front-matter or unlisted entry resets all of them (as the single section counter does now).
* `s2:count:5` (the existing `count` directive, one shot, now per depth) makes the next depth-2 section number 5.

### Numerals, letters and labels at every depth (what keeps working)

The existing directives gain an optional depth digit on the prefix and are positional exactly as now:

```
s:number:arabic                    # every depth: arabic        -> §1.2.3
s2:number:letter                   # depth 2: A, B, C           -> §1.A
s3:number:roman-lower              # depth 3: i, ii, iii        -> §1.A.ii
s1:label:Article                   # depth 1 gets a label
s1:number:roman                    #                            -> Article II
s2:label:Section                   # depth 2 gets a label       -> Section 3
```

* `s:directive:value` (no digit) sets the state of ALL depths from that point; `s2:directive:value` sets depth 2
  only, from that point.  Later lines win, as with every positional directive.
* Styles are the existing ones (`arabic`, `roman`, `roman-lower`, `letter`, `none`); each depth has its own.
  Details tbd: a lowercase letter style (`letter-lower`) if wanted.
* Switching a book between Arabic and Roman, at the chapter, the part, the section or any depth, is therefore one
  directive line, as it is today.

### How a nested section is displayed

* A depth with a LABEL shows its label and its OWN number only: "Article II", "Section 3".
* A depth with NO label shows "§" and the path of the numbers of the consecutive unlabelled depths down to it,
  starting after the nearest labelled ancestor: with no labels "§1.2.3"; with depth 1 labelled Article and
  depths 2 and 3 not, depth 2 is "§1" and depth 3 is "§1.2".
* Cross-reference flags: `|n` is this depth's own number ("3"); a new `|f` is the full chain from the first depth
  down, "Article II, §1.2" (details tbd; the default is the display above).
* `{{s:id01102}}` in prose uses the display above, so a moved or renumbered section updates every reference, as
  chapters do.

### `k` is dropped: ported to nested sections (the PDF is byte for byte the same)

DECIDED (the author, 2026-11-25): "if k has no functionality that s doesn't, drop it and port to s"; and "byte
identical" means that the PDF stays the same, nothing more.  `k` had one thing `s` lacked, a path that begins
with the number of the CHAPTER ("§3.7"), and one thing `s` already has, an explicit number (`count`).  So:

* a new section directive `root`: `s:root:chapter` makes the path of the sections after it begin with their
  chapter's number ("§3.1", and "§3.1.1" one layer down); `s:root:section` (the default) starts at the section's
  own counter; `s:default:root` puts it back;
* `s:count:N` without a depth numbers the next section, at whatever depth it comes (a one-shot);
* the `k` prefix and the dotted UUID `idNNNNN.MINOR` are gone from the language;
* `tools/k2s.py OUTLINE SRC_DIR` moves a book: it wraps each run of `k:` lines in `s:root:chapter`, `s:count:1`
  ... `s:root:section` (and an `s:count:N` after the run so the plain sections go on from where they were),
  gives every entry a fresh UUID, and rewrites the `{{k:...}}` tokens of the chapters.

Done and checked: speedrun (16 `k` entries in 2 runs, 72 tokens in 25 files) built from the ported outline gives
a PDF byte for byte the same as the PDF of the old Python engine on the unported book (typst with a fixed
creation timestamp).  `number_map.csv` says `section` where it said `stack`, which is not part of the PDF.

### Headings and the table of contents

* Markdown: the author writes the heading level of the depth: `##` for depth 1, `###` for depth 2, `####` for
  depth 3.  `check` warns when the heading level and the depth disagree.
* Template: `template/book.typ` and `template/book.html.typ` already style heading levels 2 and 3; levels 4 to 6
  get styles of their own (details tbd: sizes), and the table of contents depth is a `book.conf` setting
  (`toc-depth`, default as now).

### Grammar, engine, files

* `grammars/outline.hbnf`: the section prefix may be followed by a digit; two new line forms `s+` and `s-`.
  The parser is regenerated with hbnf (`grammars/regen.sh`).
* `src/outline.adb`: a `Depth` and a layer in the load state, a counter for each depth, the one-layer checks, the
  display rule above; `Row` gains `Depth`.
* `number_map.csv`: a `depth` column appended at the end (the existing columns do not move).
* Tests (aunit): numbering of nested sections, the restarts, the one-layer errors, `s+`/`s-` with a bare `s`,
  mixing `sN:` with the shifts, every number style at every depth, labels and the path rule, the references
  `{{s:...}}` with `|n` and `|f`, and that the existing books (anwealdaboc, speedrun, viking-poets and the
  pdp64 manuals) build to the same files as before.
* Docs: `LANGUAGE.md`, `README.md`, `man/buildabook.1`, `NEWS`.

## Parts, "Books" and volumes

DECIDED (the author, 2026-11-25): a PART is enough for the "Books" inside a book (the Lord of the Rings printed two
"Books" in each physical volume: `p:label:Book`, `p:number:roman`).  No new kind, no restart scope is needed for
that; parts exist and work today.  (Chapter numbers continue across parts unless `c:count:1` restarts them.)

DECIDED: a VOLUME is a different thing, a top-level construct for multi-book sets: an encyclopedia, a trilogy, a
series.  Each volume is its own book, with its own directory, outline, configuration, PDF and cover.  The set
keeps them together so that the volumes can CROSS-REFERENCE each other ("so volumes can xref each other"), as an
encyclopedia does: topic Antelope, volume 2, page x.

Sketch (details tbd, to be settled before any code of this part):

* A series file at the top, an index mapping volume names to directories:

  ```
  # series.txt
  v:antelope   vol-01-a-to-b      Volume 1, A to B
  v:zebra      vol-02-c-to-z      Volume 2, C to Z
  ```

  Each directory is an ordinary book (its own `outline.txt`, `book.conf`, chapters), buildable alone.
* `buildabook series` builds every volume and writes ONE combined number map for the set, so that a reference
  can point into another volume.  A reference names the volume: `{{c:antelope:id00042}}` ("Volume 1, Chapter 3"
  or the volume's own wording), with the page flag `|page` giving the page in that volume.  Within one volume
  the existing references are unchanged.
* Page references across volumes need the other volume's page numbers, so the series build is two passes (build
  all, read the page markers of every volume, build again with them), as one book's page references work today.
* Whether the volume names are also a heading level in a combined set title page, a combined index, or a
  per-volume range of chapter numbers is left open.
* Nothing in this part changes how a single book builds.

## Order of work, once approved

1. Nested sections with the one-layer rule and the numerals (no volumes yet).
2. `s+` and `s-`.
3. Heading and table-of-contents support in the templates; `check` warnings.
4. Volumes: the series file, the combined number map, cross-volume references (a separate piece of work).

Each step keeps every existing outline building to the same output, tested against the four books.

## Volumes: as built (2026-11-25)

The author asked for **one outline for the whole set** and **one run that resolves every cross-reference across
volumes** ("volume chap sec page etc."), so the single-outline form was built, not the series file of the sketch above.

* **The outline.** `v:id00900  Title` rows start the volumes. Each is the kind `Volume` (label `Volume`, short `Vol`,
  `arabic`; the directives `label`, `number`, `count` apply). Chapters, parts and appendices are numbered afresh
  in each volume; UUIDs stay unique over the whole set. An outline with any `v:` row needs every entry after one
  (an error naming the entry otherwise); an outline with none is a plain book, byte for byte as before. Each row
  of the outline carries its volume (`Row.Volume`); `number_map.csv` of a set has a `volume` column at the end.
* **book.conf.** A `volumes` block, one sub-block per volume UUID, with `slug`, `src`, `template`, `html-template`,
  `cover-src`, `cover`, `description`, `readme`. The grammar of book.conf is generic, so it needed no change. One
  `filemap.txt` serves the set (required for a set); a bare file name is looked up in the volume's `src`, so two
  volumes may both have an `intro.md`.
* **Tokens.** The UUID names the target wherever it is, so existing tokens work as they are; the output says
  "Volume 2, Chapter 1" when the target is in a volume other than the one being rendered. Flags `|v` (always),
  `|local` (never); `{{c:id00910:id00003}}` names the volume as well and is checked; `{{v:id}}` is the volume itself;
  `{{toc}}` lists the volume, `{{toc:all}}` all of them. This extends the grammar (`prefix:uuid`) by an optional
  middle part only where it was asked for; the author's example `{{c:vol:id00042}}` is that three-part form.
  Rejected alternative: making the volume part of every token (`c:vol:id`), because the UUID is already global and
  a required middle part would have broken every existing book.
* **Pages of another volume** are known by **exchanging page maps**. The `book.typ` of a volume ends with a block
  (only in a set, so a plain book's `book.typ` is unchanged) that records the page of every chapter, section and anchor
  by reading the same `pg-` labels `pageof` reads; after `typst compile`, `typst eval` (or `typst query` in older
  Typst) reads it and the PDF stage writes `rendered/<slug>.pages.csv`. The typst stage of every volume loads all
  the page maps. A reference to a page not yet known is `?` with a warning. The default build repeats typst+pdf of
  all volumes while a page map that a reference depends on changed, at most five passes, and fails if it does not settle
  (references that are numbers of the outline need no pass). Two volumes citing each other's pages converge in two
  passes in the test.
* **Each volume its own files:** `rendered/<slug>/` (book.typ, chapters), `<slug>.pdf`, `<slug>.html`,
  `<slug>-number_map.csv` (its entries only), the cover and spine from that PDF (`<slug>-cover.typ`), and the README
  (`README-<slug>.md`); `number_map.csv` of the set. `--volume` does one. Not done: a combined title page or index of the set,
  and a cross-volume contents of the sections; the contents list of a volume is its own (`{{toc:all}}` is the set's).
* **For the pdp64 manual and its annex:** two volumes, the manual chapters and the annex chapters, `{{s:...}}` of
  a manual statement written in an annex row resolves to "Volume 1, §3.7.2" and the annex PDF carries the page of
  it in the manual if `{{page:...}}` is used.

## Sets: the title page, the index, the back matter (2026-11-25)

The author asked for what an encyclopedia has: a title page for the set, one index across the volumes, and a volume at
the end for notes and references. Built (LANGUAGE.md has the syntax):

* **The set title page.** A `set` block in `book.conf` (title, subtitle, author, year, `contents volumes|chapters`,
  `half-title`, `template`, `html-template`, `slug`), kept apart from the metadata of each volume's template. `buildabook set`
  writes `rendered/set/book.typ` (bindings `set-title`, `set-subtitle`, `set-author`, `set-year`, `set-contents`, `set-volumes`
  above the template) and compiles `<slug>.pdf`, and `--with-html` the HTML. The default templates are `template/set.typ`
  and `template/set.html.typ` (built into the program too; `set --print-set-template` prints it, and a test checks that
  the two are the same). With `half-title yes` every volume gets a half-title page at the `// {{HALF-TITLE}}` marker of its
  template, else before its first chapter. The default build makes the set page last.
* **The index.** Markers `{{ix:main!sub@sortkey|see:X|seealso:Y|start|end}}` in the text, `{{index}}` where it is printed.
  Chosen: the author puts `{{index}}` in whatever volume he wants (the last, like an encyclopedia, or a volume of
  its own), because the mechanism needs no designated place, and the page numbers are exact, because they come from
  the page maps of every volume, exchanged as for references to pages (the index is the biggest consumer of them; its
  own volume is last, so its numbers settle in the second pass). Collation is by byte, case-insensitive, on the sort key
  (the shown text unless `@key`), so it is the same on every machine. In the Markdown copy the places are the volume and the
  section of the marker.
* **Back matter.** There is no new kind of volume: the notes-and-references volume is the volume whose text holds
  `{{notes}}`, `{{references}}` and the `{{bib:...}}` declarations. Footnotes are `{{fn:text}}` (the Markdown `[^1]`
  was rejected: cmarker 0.1.8 renders neither the marks nor the definitions, the shipped template turns them into
  page-bottom footnotes by a regular expression, and a note could not then be collected into another volume), numbered per chapter or per
  volume (`notes-numbering`). Citations are `{{cite:key|p:12}}` in `author-year` or `numbered` style (`cite-style`), the
  reference list is sorted, and each entry says where it is cited ("Cited on Vol 1: 3; Vol 2: 3"), as an
  encyclopedia's back-references.
* **The pre-scan.** A token that prints a list of what other volumes hold (the index, the notes, the references) and a note
  that needs its number need a scan of the whole set, in document order, before any volume is rendered. It is done once
  per stage (`rendered/set.registry`) and every volume's run, in this process or its own, reads the file; the markers get
  an anchor id from their place (volume, file, line, column) which both the scan and the rendering compute alike.
  Tokens inside a note (`{{fn:... {{cite:x}} ...}}`) are not supported: the first `}}` ends the note.

### The pdp64 manual as a set (read-only: /home/matthew/claude/pdp64)

Volume 1 is the manual (its chapters, the reference tables, the appendices as chapters), volume 2 the design notes
(`docs/design/`: open items, pending decisions, proposals, deferred items, history), volume 3 the annex of patterns
(`docs/annex/`: entries that cite manual statements as `{{s:...}}`, which read "Volume 1, §3.7.2" from volume 3) with
the notes and the references: the papers and sources that the annex entries and the design notes quote by name, with their
addresses and dates, become `{{bib:...}}` entries and `{{cite:...}}` in the text, and `{{references}}` lists each with the volumes
and pages that cite it. A statement-level section is a nested section (`s3:`), so a cross-volume citation of a manual
statement is a plain `{{s:id}}`. The demo of three volumes in `tests/features.sh` is that shape in miniature.

## Scale (2026-11-25)

The aim: a work the size of the Encyclopaedia Britannica (about 30 volumes, tens of thousands of articles as chapters,
hundreds of thousands of sections and references, an index of several hundred thousand entries) builds in minutes, in the
memory of a workstation. `tests/scale-gen.py` makes such a set, `tests/scale.sh` runs every stage over it and reports
time and memory (the figures are in README.md). What was changed for it:

* ids may have five to nine digits (`id0000042`), in the grammar (it always allowed any number of digits), in the anchor
  check, in `uuid` and in the filemap matching;
* the file lookups were quadratic: the units of a file (a pass over the outline for each of tens of thousands of files), the
  names of a directory (an insertion sort), the headings of files without a filemap (a pass over the outline for each file),
  the volumes of a place list (a pass over every row for each index entry), the references (a pass over every citation
  for each work); each is now one pass or a map;
* the scanner copies runs of text, computes the code masks only when a text has a fence (or `literal-code` is on), and
  the section-order check reads only the heading lines; the whole book is compiled with -O2 (the measured gain: a third);
* whole files are read in one block, into a heap buffer; the work runs in a task with a large stack (8 GiB reserved), because a
  chapter is one string and Ada keeps strings on the stack (a 9 MB chapter crashed with the 8 MB of `ulimit -s`);
* the volumes are built in parallel, `--jobs N` (default 4), each in a run of the program of its own, given the registry
  of the pre-scan so that it neither scans the set nor parses the outline for its volumes again; a set build repeats
  the passes while the page maps move, and the parent compares them (`<slug>.pages.csv`) and sums the number of page references
  (`<slug>.foreign`) that each run leaves;
* `BUILDABOOK_TRACE=1` prints the time of each phase of `check`.
