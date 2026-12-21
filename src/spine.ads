--  spine.ads — the cover-spine updater, the port of render.py's
--  --update-cover-spine: read the book PDF's page count with pdfinfo, compute
--  the spine width, and rewrite the #let sw line in cover.typ.

package Spine is

   Spine_Error : exception;

   --  Rewrite the "#let sw =" line in Cover_Path from Pdf_Path's page count,
   --  by the formula of Printer and Paper (see Width).  Returns True when the
   --  line was found and rewritten, False when the line is absent (the cover
   --  is left untouched).  Raises Spine_Error when Pdf_Path or Cover_Path is
   --  missing, when the page count cannot be determined (pdfinfo missing or
   --  failed), or when the printer or paper is not known.
   function Update
     (Pdf_Path   : String;
      Cover_Path : String := "cover.typ";
      Printer    : String := "";
      Paper      : String := "") return Boolean;

   --  The spine width in inches of a paperback of Pages pages.
   --     Printer     Paper                                  inches
   --     ""          "" or cream                            pages / 399
   --     lulu        cream, white                           pages / 444 + 0.06
   --     kdp         cream                                  pages * 0.0025
   --                 white, standard-color                  pages * 0.002252
   --                 premium-color                          pages * 0.002347
   --     rapido      cream (60 lb, 10 or 12 pt cover)       pages * 0.002167 + 0.025
   --                 white                                  pages * 0.002289 + 0.025
   --     sureprint   cream, white (60 lb, 12 pt cover)      (leaves * 0.108 mm + 0.87 mm) / 25.4
   --  Paper "" is cream.  Raises Spine_Error for any other printer or paper.
   function Width
     (Pages : Positive; Printer : String; Paper : String) return Long_Float;

end Spine;
