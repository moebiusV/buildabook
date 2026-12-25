--  rows.ads -- make the outline and the text hold the same entries in the same order (part of `buildabook titles`).

with Build;

package Rows is

   --  A chapter, part, appendix ... whose file has a heading with an id the outline lacks gets a row, after the block
   --  of the file that stands before it by name.  Each is proposed and asked about; Dry_Run only says.
   --  Added counts the rows written (or that would be), Left those turned down.
   procedure Add_Units (Q : Build.Request; Dry_Run : Boolean; Added, Left : in out Natural);

   --  Where the sections of the text do not stand as the outline orders them (in another order, or in another
   --  chapter's file), offer to move the text to match the outline.
   procedure Move_Sections (Q : Build.Request; Dry_Run : Boolean; Moved, Left : in out Natural);

   --  A section or figure declared in the text gets a row where the text has it.  No number may change: the files
   --  are put back when one would.
   procedure Add_Rows (Q : Build.Request; Dry_Run : Boolean; Added, Left : in out Natural);

   --  The lint's line about entries the text has and the outline lacks.  A warning: the book builds without rows.
   procedure Report_Missing (Q : Build.Request);

end Rows;
