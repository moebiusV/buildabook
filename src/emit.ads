--  emit.ads — the writers: number_map.csv and book.typ, byte-identical to
--  render.py's write_number_map / write_book_typ / _make_chapter_call.

with Ada.Containers.Indefinite_Ordered_Maps;

with Ada.Containers.Indefinite_Vectors;

with Outline;

package Emit is

   package File_Maps is new Ada.Containers.Indefinite_Ordered_Maps
     (String, String);

   package Id_Vectors is new Ada.Containers.Indefinite_Vectors (Positive, String);

   --  Write number_map.csv (the audit of every entry's UUID, kind, title,
   --  regime, number, and rendered designation).  Volume = the uuid of a volume writes the entries of that volume
   --  only; an outline with volumes has a volume column at the end.
   procedure Write_Number_Map (O : Outline.Outline_Type; Path : String; Volume : String := "");

   --  Write book.typ: the template file verbatim, then the auto-generated
   --  marker, then one #chapter(...) call per entry in outline order.
   procedure Write_Book_Typ
     (O             : Outline.Outline_Type;
      File_Map      : File_Maps.Map;
      Template_Path : String;
      Out_Path      : String;
      Volume        : String := "";
      Page_Ids      : Id_Vectors.Vector := Id_Vectors.Empty_Vector;
      Half_Title    : String := "");
   --  Volume (a uuid) writes the entries of that volume only.  Page_Ids (given for a volume) makes the book end
   --  with a block that records the page of each of those ids, which `typst query` reads back as the page map.

end Emit;
