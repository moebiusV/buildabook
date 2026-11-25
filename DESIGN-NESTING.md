# Design: nested sections, layer shifts, and the layers above the chapter

Status (2026-11-25): written at the author's request.  IMPLEMENTED: the nested sections (`s1:` to `s9:`), the
one-layer rule, `s+` and `s-`, the numerals, labels and counts at every depth, the path display, the `depth`
column in `number_map.csv` (nested outlines only) and the tests (`tests/nested.sh`).  NOT YET: `k` as a form of
nested section (`root:chapter`, `number:minor`), `|f`, the heading-level checks and the template styles for
levels 4 to 6, and the volumes.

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

* Entry kinds: `c` chapter, `p` part, `a` appendix, `d` division, `n` front matter, `u` unlisted, `s` section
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

### `k` sub-entries become a form of nested section (byte-identical for speedrun)

The author asked (2026-11-25) whether `k:` can be ported to `s:` with byte-identical output.  As first written,
this design could not: `k` differs from a nested section in three ways.

1. The first number of a `k` is the number of the CHAPTER ("§3.7" is the 7th stack of chapter 3); a nested
   section's path starts at its own counters ("§1.2").
2. The second number is NAMED, not counted: it is the minor of the `idNNNNN.MINOR` UUID (gaps and any order are
   fine), not a position.
3. `k` rows say `stack` in `number_map.csv`, and the prose and the headings write `{{k:id00003.7}}`.

So the design gains two options and one rule (details tbd for names), and then `k` is just a spelling of a
nested section:

* A path ROOT: `s:root:chapter` makes the display path of a section begin with the chapter's number ("§3",
  "§3.7", "§3.7.1"); `s:root:section` (the default) is the path described above.
* A number STYLE taken from the UUID: `s:number:minor` numbers a section by the minor of its UUID instead of by
  a counter (the counters of its children still reset as for any section).
* `k:idNNNNN.MINOR` is defined as `s1` with `root:chapter` and `number:minor` in force, and `{{k:...}}` stays
  a valid token; both are kept for ever as the short form, so no source file has to change.  `number_map.csv`
  keeps `stack` in the `kind` column for a `k` entry.

Acceptance test: the speedrun book, built by the engine before and after the change, gives byte-identical
rendered chapters, `book.typ` and `number_map.csv` (it has 16 `k` entries and 46 rendered files today, which is
the baseline recorded on 2026-11-25).  A second test writes the same outline with `s1`, `root:chapter` and
`number:minor` spelled out and checks the same text, and a third checks that the nested paths of an ordinary
book (no `k`) are unaffected.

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
