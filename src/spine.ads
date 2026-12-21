--  spine.ads — the cover geometry: read the book PDF's page count with
--  pdfinfo, work out the panel size, wrap, spine and flaps for the printer and
--  binding, and rewrite the #let tw, th, bd, sw and fl lines in cover.typ.
--  The figures and where they come from are in buildabook-conf(5).

with Ada.Strings.Unbounded;

package Spine is

   use Ada.Strings.Unbounded;

   Spine_Error : exception;

   --  The print settings, as written in book.conf or on the command line; "" = not set.
   type Print_Spec is record
      Printer : Unbounded_String;   --  lulu, kdp, rapido, sureprint
      Binding : Unbounded_String;   --  paperback (default), hardcover, dust-jacket
      Trim    : Unbounded_String;   --  WxH: 6x9, 148x210mm
      Paper   : Unbounded_String;   --  cream (default), white
      Ink     : Unbounded_String;   --  bw (default), premium-bw, color, premium-color
      Finish  : Unbounded_String;   --  matte, gloss: an order note, changes no file
      Stock   : Unbounded_String;   --  the cover stock: an order note
      Bleed   : Unbounded_String;   --  the figures of a printer's own template, used instead of ours
      Wrap    : Unbounded_String;
      Spine   : Unbounded_String;
      Panel   : Unbounded_String;   --  WxH of the front (and back) panel
      Flap    : Unbounded_String;
      --  True: rewrite all of tw, th, bd, sw, fl; False (no print block, no --binding or --trim): sw only
      Full    : Boolean := False;
   end record;

   --  Inches.  Bd is the bleed of a paperback or jacket, the wrap of a case.
   type Geometry is record
      Tw, Th, Bd, Sw, Fl : Long_Float;
   end record;

   --  The spine width in inches of a paperback of Pages pages.
   --     Printer     Paper, ink                             inches
   --     ""          cream                                  pages / 399
   --     lulu        any                                    pages / 444 + 0.06
   --     kdp         cream                                  pages * 0.0025
   --                 white, or color ink                    pages * 0.002252
   --                 premium-color ink                      pages * 0.002347
   --     rapido      cream (60 lb, 10 or 12 pt cover)       pages * 0.002167 + 0.025
   --                 white                                  pages * 0.002289 + 0.025
   --     sureprint   cream, white (60 lb, 12 pt cover)      (leaves * 0.108 mm + 0.87 mm) / 25.4
   function Compute (Pages : Positive; Spec : Print_Spec) return Geometry;

   --  A trim or panel size "WxH", in inches or (suffix mm) millimetres.
   procedure Parse_Size (S : String; Width, Height : out Long_Float);

   --  Rewrite the lines of Cover_Path from Pdf_Path's page count.  Returns True
   --  when the sw line was found (and rewritten), False when it is absent (the
   --  cover is left untouched).  Raises Spine_Error for a missing file, an
   --  unknown setting, a combination with no known figures, or a cover that
   --  lacks a line the settings need.
   function Update
     (Pdf_Path   : String;
      Cover_Path : String;
      Spec       : Print_Spec) return Boolean;

end Spine;
