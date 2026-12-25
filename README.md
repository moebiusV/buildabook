<!-- {% raw %} -->
buildabook
==========

Parent: [All Projects](https://moebiusv.github.io/) | Git Repo: [github.com/moebiusV/buildabook](https://github.com/moebiusV/buildabook) | `git clone https://github.com/moebiusV/buildabook`

buildabook turns a plain-text outline into a typeset book. One outline file
drives the chapter numbering, the table of contents, and every
cross-reference, so the book is a build artifact of a single source of order.

buildabook is a build tool for long manuscripts, written in Ada. It reads
`outline.txt`, resolves `[[token]]` cross-references inside the chapter source
files, and emits a Typst `book.typ` plus a `number_map.csv` audit. It is the
shared build script of three book projects, extracted into one program.

Why it exists
-------------

A long manuscript has a property that a single prose pass does not: every
number and every cross-reference is a claim about the whole book, and those
claims go stale the moment the structure changes. An LLM is good at prose and
bad at that bookkeeping. It writes "see Chapter 14" and, ten chapters later,
inserts a chapter so that 14 becomes 15 without noticing the reference.

buildabook removes that failure mode by separating identity from rendering.
The writer, human or LLM, never writes a number. It writes a stable reference,
`[[c:id00042]]` (or, easier to read, `[[c:id00042-memory-model]]`), and the number is computed at build time from the row order of
`outline.txt`. The UUID (`id00042`) is a name, not a number: its digits are not
the chapter's number, and a chapter named `c:id00042` can render as "Chapter 1"
if it sits first in the outline. Inserting, deleting, or reordering a chapter
is one line in the outline; every reference in the prose follows on the next
build. A number is never baked into a title, so a renumber never rewrites
prose.

The same mechanism covers the other places an LLM invents instead of computes:

* Page numbers are never written by hand. `[[page:id90001]]` resolves through a
  native Typst lookup, so a reference stays correct across repagination.
* The table of contents is generated from the outline, never typed.
* A token's prefix is checked against the target's kind, so a wrong prefix or
  a typo'd UUID fails the build instead of shipping a wrong reference.
* `buildabook check` fails on duplicate UUIDs, unmatched files, and
  unresolvable tokens before any PDF is produced.

The division of labour is deliberate. The LLM writes prose and stubs in the
outline and chapter files; buildabook does the numbering, the references, and
the consistency checks, which are the parts a prose pass cannot hold in its
head.

What it does
------------

* **Numbering from order.** Chapters (appendices are chapters), parts and sections (to nine
  layers: `s1:` to `s9:`) are numbered from their row position in `outline.txt`, never
  from their UUID digits.
* **Directives.** `label`, `number`, `count`, `default`, `none` and, for sections, `root` change the
  rendering regime for the entries of a prefix that follow them. The regime is
  snapshotted onto each entry, so a cross-reference renders with the regime in
  force at the target's position.
* **Titles from the text.** A chapter's or section's title is what stands in its heading beside its token
  (`# [[c:id00042]] How Memory Works`). The outline's title is optional; if the two differ the build stops, and
  `buildabook titles` makes them agree.
* **Cross-references.** `[[c:id00042]]`, `[[c:id00042|n]]`, `[[c:id00042|s]]`,
  `[[cc:id00001,00002]]`, `[[toc]]`, and the `s:` form resolve at build
  time.
* **Page references.** `[[page:ID]]`, `[[c:id00042|page]]`, and `[[anchor:ID]]`
  compile to native Typst `locate()` lookups, one pass, always exact.
* **Number map.** `number_map.csv` lists every entry's UUID, kind, title,
  regime, computed number, and rendered designation, for auditing a regime
  change before compiling.
* **Tables of any length.** A Markdown table is never cut at a number of rows: in the PDF it breaks at the
  page with its header repeated and its rows whole; in the Markdown copy it is just a table.
* **Figures** (`f:`) with a counter of their own, numbered within their chapter (`Figure 5.1`).
* **Volumes** (`v:`): one outline for a set of books; every volume its own PDF, HTML and number map, one run
  resolves every cross-reference across volumes, volume, chapter, section and page.
* **A plain Markdown copy** (`buildabook markdown`): real numbers, no page markers, no raw Typst, for GitHub.
* **No collisions.** Only a known token opens on `[[`, so Markdown links and Typst content blocks need no escape;
  `\[[c:...]]` writes a token as text, and an option leaves code literal.
* **Sections in outline order**: a chapter whose sections stand in another order than the outline is written in
  outline order, with a warning.
* **One PDF with the cover.** The default build keeps the cover (one wide spread for the printer) and the book PDF
  apart. `buildabook full` (or `--with-full` on the default run) adds a third file, `<slug>-full.pdf`, with the front
  cover as page 1 and the back cover as the last page, cut from the spread at trim size; the book's outline, links
  and page labels carry over. Needs `qpdf`; the cover source must give `tw`, `th`, `bd` and `sw` in inches.
* **Cover spine.** `buildabook cover` rewrites the spine width in `cover.typ`
  from the PDF page count, then compiles the cover.  `printer lulu|kdp|rapido|sureprint` in the cover block of
  `book.conf` (or `--printer`) uses that printer's formula; see buildabook-conf(5).
* **Print settings.** A `print` block in `book.conf` names the printer, the binding (paperback, hardcover, dust
  jacket), the trim, paper and ink; the cover stage sets every cover size from it and `trim` sets the page size.
* **Watermark.** `watermark { ... }` in `book.conf` holds Typst that is laid over every interior page, never the
  cover: a review or draft stamp. `--no-watermark` builds without it.

Documentation
-------------

* `LANGUAGE.md` — the outline language, the tokens, sets of volumes.
* `buildabook(1)` — subcommands, options, exit status, upgrading.
* `buildabook-outline(5)`, `buildabook-chapter(5)`, `buildabook-conf(5)`, `buildabook-filemap(5)`,
  `buildabook-numbermap(5)`, `buildabook-template(5)` — the file formats.
* `INSTALL`, `NEWS`, `ChangeLog`.

A book in five minutes
----------------------

    outline.txt          c:id00001
                         s:id00101
    chapters/one.md      # [[c:id00001]] How Memory Works

                         ## [[s:id00101]] The Arena

                         See [[s:id00101]] on page [[page:id00101]].

    cp BUILDABOOK/template/book.typ book.header.typ   # the look of the pages; BUILDABOOK is the source tree
    buildabook check     # everything resolves?
    buildabook           # <slug>.pdf

Upgrading a book written with `{{...}}`
---------------------------------------

Until 0.1.0 tokens were written in doubled braces. Braces are now ordinary text, so an unconverted book builds
without an error and prints them. Run `tools/migrate-tokens.py BOOK` to see the changes and
`tools/migrate-tokens.py --write BOOK` to make them; change by hand any program of yours that writes chapter files.

Building
--------

buildabook is Ada 2022, built with gprbuild. It does not need hbnf to build:
the parsers hbnf generates (for the outline, `book.conf` and the chapter text, from
`grammars/*.hbnf`) are checked in, and `make regen-parsers` (`grammars/regen.sh`) regenerates them
with hbnf 0.7.0 or later. The canonical toolchain is the ada-on-alpine overlay,
packaged as the `ada-toolchain:edge` container image.

    ./configure
    make
    make check        # the aunit suite, tests/nested.sh and tests/features.sh
    make install      # installs buildabook and its man pages (--prefix=$HOME/.local for one user)

`configure` checks for gprbuild and the GNAT compiler (and that aunit is
visible, for `make check`; hbnf is optional, for `make regen-parsers`). `build.sh` wraps the whole build in the container if you prefer
that to a host toolchain.

Usage
-----

    buildabook               typst -> pdf -> cover
    buildabook typst         render rendered/book.typ + number_map.csv
    buildabook pdf           compile rendered/book.typ with Typst
    buildabook html          render with the HTML template, compile to <slug>.html
    buildabook cover         update the cover spine, compile cover.typ
    buildabook full          the cover and the book in one PDF: front cover, the book, back cover (<slug>-full.pdf)
    buildabook check         validate outline, filemap, and tokens; emit nothing
    buildabook number-map    write number_map.csv only
    buildabook markdown      resolve every token, write plain Markdown to rendered-md/ (for GitHub)
    buildabook set           the title page of a set of volumes
    buildabook titles        make the titles of the outline and the headings agree (--dry-run)
    buildabook rename OLD NEW rename a [[#name]] and every citation of it
    buildabook uuid [c|p|d|n|u|s|v|f [slug]]  print the next free UUID
    buildabook readme        rebuild README.md from the outline, DESCRIPTION.md and the .desc sidecars (tagline, dates)

A command-line flag overrides `book.conf`, which overrides the built-in
default. The default (`buildabook` with no subcommand) runs typst, pdf and cover
in order; a stage that fails stops the run, and no `cover.typ` just means the
cover is skipped. Before building, the titles of the outline and of the headings
are compared (`--force` builds although they differ).

Exit status, for shell scripts: 0 success; 1 an error in the book or the build (a token that does not
resolve, a malformed outline or `book.conf`, a missing file, `typst` failing; `buildabook typst` fails when a token
does not resolve, although it still writes the file with the `[[ERROR:...]]` in place); 2 a usage error (an unknown
subcommand or option, an option without its value). Warnings go to standard error and do not change the status.
`buildabook(1)` has the table and the reason for 0/1/2 over the sysexits codes.

How it works
------------

The pipeline is one source, one document, one pass:

    chapters/*.md + outline.txt + filemap.txt
          |
    buildabook typst   parse the outline, number it, resolve every [[token]],
          |            and emit rendered/book.typ
    typst compile rendered/book.typ   ->   the PDF

The engine parses `outline.txt` with an hbnf-generated parser, applies the
directives in one positional pass, and snapshots the regime onto each entry.
It then builds a token map (`c:id00042 -> "Chapter 42"`, and so on) and rewrites
each chapter source, substituting tokens and planting page markers. The
resulting Typst document imports a template and calls `#chapter(...)` once per
entry.

Size and speed
--------------

The figures below were measured before the chapter text was read by a generated parser (December 2026). That made
`typst` and `markdown` about twice as slow, and `check` nearly so, on a synthetic set with a token every 150 bytes;
the large run has not been repeated.

buildabook is meant to build a work of the size of an encyclopedia. `tests/scale.sh` builds a synthetic one (30 volumes and a
notes-and-index volume, 60,000 articles as chapters, 479,000 sections, 90,000 figures, a table of 10,000 rows, a bibliography,
about 540,000 index markers, notes and citations, 870,000 lines of outline in a 629,130-row outline, 1.5 GB of Markdown in
60,000 files, ids of seven digits) and times every stage. On a 12-core workstation with 61 GB of memory:

| stage | wall time | peak memory (largest process) |
|---|---|---|
| `check` (outline, 60,000 files, 1.5 GB of tokens, the pre-scan of the index, notes and citations) | 1 min 57 s | 5.6 GB |
| `number-map` (the set and each of 31 volumes) | 19 s | 1.6 GB |
| `typst` (31 volumes, four at a time, the index volume included) | 6 min 1 s | 6.2 GB |
| `typst` again (the second pass for the page maps) | 6 min 20 s | 6.2 GB |
| `markdown` (31 volumes, with the index) | 6 min 6 s | 6.2 GB |
| `set` (the title page of the set) | 19 s | 1.6 GB |

Before the work on speed the same `check` took 5 min 6 s (after the first fixes; the original passes grow with the square of
the size, which put it at about an hour and a half when extrapolated from the 3,600-article set it was first measured on: 18 s,
now 7 s). The causes were quadratic passes, each now one pass or a map: the units of every file (a pass over the outline for
each of tens of thousands of files), the volumes of every index entry (a pass over all rows), the citations of every work, the
names of a directory (an insertion sort), the headings of the files of a book without a filemap; and a scanner that copied each
byte of a chapter through an unbounded string and re-read each heading line for each token. At 10,000 articles `check` went from 44 s to
15 s; the whole book is also compiled with `-O2` now (a third off).

What was not measured here: Typst compiling the volumes. The volumes of the synthetic set are about five times the size of
a volume of a printed encyclopedia (2,000 articles of 20 KB, tens of thousands of pages each); a sample of two volumes of 776 and
722 pages is built by the same script, and Typst took 4.3 s and 685 MB for the 776 pages (5.5 ms and 0.9 MB a page,
linear in the pages: a 1,000-page volume is 6 s and 0.9 GB; a volume of 20,000 pages would be two minutes and about 17 GB, which
is where a volume should be split). The default build of a set repeats the typst and PDF stages until the page maps stop
changing (three passes for the sample, two when no index or cross-volume page reference depends on a page), so the cost of
a full build is the passes times the lines above plus the Typst time of the volumes.

Limits: an id is `id` and five to nine digits (999,999,999 ids); there is no limit on the number of volumes (the runs of
`--jobs N` are processes, four at a time by default); the tens of thousands of files of a volume are read one at a time; memory
is about 9 KB for each row of the outline (the outline, the filemap and the page maps are in memory in each process; four volumes
at a time are four processes: 6 GB each at this size; `--jobs 1` for less); a single chapter may be hundreds of megabytes (the
text is held on the heap, never on the stack: the stack stays under 1 MB). `BUILDABOOK_TRACE=1` prints
the time of each phase of `check`.

Configuration
-------------

`book.conf` supplies per-book metadata and build paths, in obconf syntax
(bareword or `"quoted"` directives, `{ }` blocks, `#` comments):

    title "Telegraph to Turbo Jet"
    author "David Walther"
    slug   speedrun-telegraph-to-turbo-jet

    build {
        outline    outline.txt
        src        chapters
        out        rendered
        template   book.header.typ
        number-map number_map.csv
    }

    cover {
        source cover.typ
        output speedrun-cover.pdf
    }

Every field is optional and every `--`-flag overrides it. The `slug` derives
the PDF and cover output names; the `print` block says how the book is printed
and `watermark { }` holds a stamp for the pages; the `build` and `cover` blocks name the input
and output paths. A malformed file is reported as `file:line:col: message`.
Its parser is generated by hbnf from `grammars/book_conf.hbnf`.

The template
------------

A book supplies its own Typst template (`book.header.typ`, or `template` in `book.conf`); `template/book.typ` in the
source is the one to copy. The contract a template must honour is documented in
`LANGUAGE.md`: define `book-title`, `running-title`, `fm-pages`, `body-pages`,
`chapter(path, token, part, toc)`, `pgan(id)`, `pageof(id)`, and import
cmarker.

`buildabook html` uses a second template, `book.html.typ` beside `book.conf` (or
`html-template` in the `build` block; `template/book.html.typ` is the default to
copy). It is written in HTML elements, because Typst's HTML export drops layout
calls such as `align`, `pad` and `v()` together with their contents. It renders
the same chapters with the same numbers as the PDF, to `rendered/book-html.typ`,
and compiles that with `typst compile --features html --format html` to one HTML
file. Typst calls its HTML export experimental, so it needs a recent typst-cli
(0.13 or later). Each chapter heading's id is `ch-` and its file name without `.md`, and
once `<slug>.html` exists `buildabook readme` links the contents of the book to
those ids.

Limitations
-----------

* **Line-oriented.** A title or directive value runs to end of line, so it
  cannot contain a literal newline. There is no trailing-comment syntax.
* **UUIDs, not names.** Each entry is addressed by a UUID of five to nine digits, with an optional slug. The writer
  must look up a UUID rather than a number when writing a reference. The
  `number_map.csv` is the look-up aid.
* **Sections need their token for page refs.** A `[[page:...]]` reference to a
  section requires that section's heading to carry its token
  (`## [[s:id02104]] Title`), because that token is what plants the page
  marker.
* **One document per book or volume.** A book is one Typst document. A set of books is one outline with `v:`
  rows, and each volume is its own document (see Volumes in `LANGUAGE.md`).
* **Toolchain weight.** Ada, gprbuild and Typst are more to install
  than a Python script. In exchange the numbering and reference machinery is
  checked at compile time and the output is reproducible.

Repository hooks
----------------

The three de-claude git hooks in `githooks/` strip and block commits that credit
or mention Claude or Anthropic. Enable them in a clone with:

    make install-hooks        # or: git config core.hooksPath githooks

Copying
-------

ISC. See `COPYING`. The authors are in `AUTHORS`; changes are summarised in
`NEWS`.

    https://github.com/moebiusV/buildabook

<!-- {% endraw %} -->
