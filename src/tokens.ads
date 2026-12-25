--  tokens.ads — the [[token]] resolver and TOC generator, the second half of
--  the numbering engine.  Ports render.py's resolve_token / _resolve_stack /
--  _resolve_chapter_list / generate_toc so the substituted prose and the
--  table of contents match render.py byte for byte.

with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Containers.Indefinite_Ordered_Sets;
with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Outline;

package Tokens is

   use Ada.Strings.Unbounded;

   Tokens_Error : exception;

   package Str_Vectors is new Ada.Containers.Vectors (Positive, Unbounded_String);
   package Str_Sets is new Ada.Containers.Indefinite_Ordered_Sets (String);

   package Str_Maps is new Ada.Containers.Indefinite_Ordered_Maps (String, String);

   --  How a page reference is written: as a Typst lookup (the PDF and HTML books), or as the number itself, read
   --  from a page map (the plain Markdown copy has no pages of its own).
   type Page_Handling is (Typst_Pages, Plain_Pages);

   --  What the pre-scan of a set finds in the text of every volume, in document order: index markers, footnotes
   --  and citations (the bibliography entries are kept apart).  Each has an anchor id, whose page the page maps
   --  give.
   type Occ_Kind is (Occ_Index, Occ_Note, Occ_Cite);

   type Occurrence is record
      Kind    : Occ_Kind;
      Id      : Unbounded_String;   -- the anchor id: "ix", "fn" or "ct" + volume + file + line + column
      Volume  : Unbounded_String;   -- uuid of the volume
      Unit    : Unbounded_String;   -- uuid of the chapter (or other unit) whose text it is in
      Section : Unbounded_String;   -- uuid of the nearest section heading before it, "" for none
      Text    : Unbounded_String;   -- index: the entry "main!sub"; note: the text of the note; cite: the keys
      Flags   : Unbounded_String;   -- index: the flags after |, separated by |; cite: the locator
      Number  : Natural := 0;       -- note: its number as shown
   end record;
   package Occ_Vectors is new Ada.Containers.Vectors (Positive, Occurrence);
   package Id_Vectors is new Ada.Containers.Vectors (Positive, Positive);
   package Id_Maps is new Ada.Containers.Indefinite_Ordered_Maps (String, Positive);

   type Bib_Entry is record
      Key       : Unbounded_String;
      Author    : Unbounded_String;
      Title     : Unbounded_String;
      Year      : Unbounded_String;
      Place     : Unbounded_String;
      Publisher : Unbounded_String;
      Address   : Unbounded_String;
      Note      : Unbounded_String;
      Number    : Natural := 0;           -- place in the sorted list of references (the number of the numbered style)
      Suffix    : Unbounded_String;       -- "a", "b" ... when author and year are the same for several entries
   end record;
   package Bib_Maps is new Ada.Containers.Indefinite_Ordered_Maps (String, Bib_Entry);

   type Resolver is tagged record
      O          : Outline.Outline_Type;
      Anchor_Ids : Str_Sets.Set;   -- [[anchor:ID]] ids registered by the pre-pass
      Anchor_Vol : Str_Maps.Map;   -- the volume (uuid) each anchor is in; empty for a book without volumes
      Current_Vol : Unbounded_String;   -- the volume being rendered ("" = the book has none)
      Pages      : Page_Handling := Typst_Pages;
      Page_Map   : Str_Maps.Map;   -- id -> page, of every volume (read from the page maps of earlier PDF builds)
      Plain      : Boolean := False;   -- the plain Markdown copy: anchors vanish, no raw Typst is ever written
      Occs       : Occ_Vectors.Vector;     -- the pre-scan of a set (see above)
      Occ_By_Id  : Id_Maps.Map;
      Bib        : Bib_Maps.Map;           -- the bibliography entries declared with [[bib:...]]
      Notes_Per_Volume : Boolean := False; -- footnotes numbered per volume (default: per chapter)
      Cite_Numbered    : Boolean := False; -- citations as [3] (default: author-year)
      Cf_Label         : Unbounded_String := To_Unbounded_String ("cf.");   -- the lead word of a |cf reference: (cf. Chapter 8, page 70)
      Page_Word        : Unbounded_String := To_Unbounded_String ("page");   -- the word before the page number
      Xref_Auto        : Boolean := False;   -- every plain reference carries its page (the xref of the build block is set)
      Targets    : Str_Maps.Map;   -- what a [[r:...]] can link to: name or id -> its file (in a set: slug/file)
      Vol_Dir    : Unbounded_String;   -- the slug of the volume being rendered, which names its directory ("" = none)
      Cited      : Str_Sets.Set;   -- the names and ids some [[r:...]] cites (a listed one gets an anchor in Markdown)
      Vol_Rows   : Id_Vectors.Vector;      -- the indexes of the volume rows of the outline, in order (set by the pre-scan)
      Note_Count : Natural := 0;           -- pre-scan state of the numbering of the notes
      Note_Scope : Unbounded_String;
      Seen_Notes_Token : Boolean := False; -- a [[notes]] token exists somewhere
      Seen_Refs_Token  : Boolean := False; -- a [[references]] token exists somewhere
   end record;

   --  The place the token being resolved stands at (file, line, column of its [[), which names its anchor.
   procedure Set_Position (File : String; Line : Natural; Col : Natural);

   --  The anchor id of an occurrence: Prefix is "ix", "fn" or "ct".
   function Occ_Id (Prefix : String; Volume : String; File : String; Line : Natural; Col : Natural) return String;

   --  The pre-scan: record a token of the kinds above found at this place (a token of another kind is ignored);
   --  declares the bibliography entries and numbers the notes.  Raises Tokens_Error on a malformed one.
   procedure Register_Token
     (R : in out Resolver; Token_Body : String; Volume, Unit, Section, File : String; Line, Col : Natural);

   --  After the pre-scan: number and label the bibliography (call once).
   procedure Finish_Pre_Scan (R : in out Resolver);

   --  A warning that the last Resolve call left (a page of another volume that is not yet known); "" = none.
   --  Reading it clears it.
   function Take_Warning return String;

   --  How many page references to another volume have been resolved since the last reset (the build repeats a
   --  set of volumes until their page maps settle, and needs to know whether any reference depends on them).
   function Foreign_Page_Refs return Natural;
   procedure Reset_Foreign_Page_Refs;

   --  Resolve the body of a [[…]] token (the text between the braces, raw).
   --  Raises Tokens_Error on any unresolvable or mistyped token.
   function Resolve (R : Resolver; Token_Body : String) return String;

   --  Build the Table of Contents from outline row order, in the markdown form
   --  render.py emits (parts bold, chapters/appendix/division as list items).
   function Generate_Toc (R : Resolver; All_Volumes : Boolean := False) return String;

   --  render.py's join_and: "a", "a and b", "a, b, and c".
   function Join_And (Items : Str_Vectors.Vector) return String;

end Tokens;
