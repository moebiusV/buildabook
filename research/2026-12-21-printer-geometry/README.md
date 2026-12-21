# Printer cover geometry, read 2026-12-21

The figures in src/spine.adb and buildabook-conf(5).  The PDFs and scripts are the printers' own files and are not
committed; the saved page texts are.

## Lulu
- https://assets.lulu.com/media/templates/book/lulu-book-template-us-trade.zip (and -a4.zip): the cover template
  PDFs `lulu/lulu-us-trade-hardcover-template.pdf`, `-dust-jacket-template.pdf`.  Read with OCR.
  - case wrap, US Trade: total 14 x 10.75 in at a 0.25 in spine: panel 6.25 x 9.5, wrap 0.625.  A4 agrees
    (panel 8.52 x 12.19, wrap 0.625).  Hinge 0.4375, safety 0.625 from the wrap edge.
  - linen wrap dust jacket: total 20 x 9.75 in at a 0.25 in spine: panel 6.25 x 9.25, bleed 0.25, flap 3.375.
- https://assets.lulu.com/media/guides/en/lulu-book-creation-guide.pdf: hardcover spine table by page count.
- `pages/*Casewrap*`: help article 64000308572.  It says the wrap is 0.75 in past the trim; the template, which
  is what one draws on, gives 0.625.  The template is followed.

## KDP
- `pages/*GDTKFJPNQCBTMRV6*`: hardcover cover help.  https://kdp.amazon.com/cover-calculator confirmed it at
  6x9 and 8.25x11: wrap 0.591, panel = trim + 0.197 x 0.236, spine = pages x paper + 0.189, hinge 0.394.
- `pages/*G201953020*`: paperback cover help (paper thickness per page).

## Sure Print
- https://sureprintanddesign.ca/short-run-book-printing-calculator/: the spine is computed by the page's script:
  leaves x 0.108 mm (60 lb) plus the cover, 0.87 mm (12 pt card) or 5.0 mm (2000 gsm case boards).  It publishes
  no hardcover wrap or panel size: book.conf has to give them.

## Rapido
- `pages/*spine_width*`: spine calculator, paperback only as far as the formula in buildabook-conf(5) goes.
