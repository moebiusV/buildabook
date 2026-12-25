--  outline.ads — the numbering engine: parse outline.txt, apply directives
--  positionally, snapshot the per-prefix regime onto each entry, and number.
--
--  This is the port of render.py's Outline class (its _parse/_apply_directive/
--  display) into Ada, over the hbnf-generated tree (Outline_Grammar).  The
--  display() output feeds the TOC and every [[token]] substitution, so it must
--  match render.py byte for byte.

with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

package Outline is

   use Ada.Strings.Unbounded;

   type Kind is (Chapter, Part, Division, Front_Matter, Unlisted, Section, Volume, Figure);

   type Number_Style is (Arabic, Roman, Roman_Lower, Letter, Letter_Lower, No_Number);

   --  A resolved content entry: the regime snapshotted at its outline position
   --  plus its computed number.
   type Row is record
      Token          : Unbounded_String;   -- "c:00001"
      K              : Kind;
      Uuid           : Unbounded_String;   -- "id00001", never with a slug
      Slug           : Unbounded_String;   -- the slug written after the id in the outline ("" = none)
      Title          : Unbounded_String;
      Parent         : Unbounded_String;   -- parent uuid (sections/sub-entries); else ""
      N              : Natural := 0;       -- computed number
      Has_N          : Boolean := False;
      Suffix         : Unbounded_String;   -- what count: wrote after the number: the "A" of "4A", the ".1" of "12.1"
      Own_Heading    : Boolean := False;   -- sN:heading:own: where it stands, a section shows its own part, "(a)", not the path
      Own            : Unbounded_String;   -- that part, as its depth's format writes it
      Label          : Unbounded_String;   -- "" means none
      Short          : Unbounded_String;   -- "" means none
      Style          : Number_Style := No_Number;
      Suppress_Title : Boolean := False;
      Toc            : Boolean := True;
      Depth          : Positive := 1;      -- a section's depth: 1 (s, s1) to 9 (s9); 1 for every other kind
      Path           : Unbounded_String;   -- a section's path of numbers, "1.2.3" (without the sign), or a figure's "5.1"; "" for every other kind
      Sec_Prefix     : Unbounded_String;   -- an unlabelled section's sign: "§" by default, "" for none, "Section" ...
      Volume         : Unbounded_String;   -- the uuid of the volume the entry is in ("" = the outline has no volumes)
      Line           : Natural := 0;       -- the line of the outline the row stands on (0: declared in the text)
      Named          : Boolean := False;   -- declared in the text, not by a row of the outline
   end record;

   package Row_Vectors is new Ada.Containers.Vectors (Positive, Row);
   subtype Row_List is Row_Vectors.Vector;

   --  uuid → 1-based index into Rows.
   package Uuid_Maps is new Ada.Containers.Indefinite_Ordered_Maps
     (String, Positive);

   type Outline_Type is record
      Rows    : Row_List;
      By_Uuid : Uuid_Maps.Map;
      Excluded : Uuid_Maps.Map;     -- ids whose row begins with "#": left out of the book, never added back
      Nested  : Boolean := False;   -- True when a section is deeper than 1 (number_map.csv then has a depth column)
      Has_Volumes : Boolean := False;   -- True when the outline has v: rows (number_map.csv then has a volume column)
   end record;

   Outline_Error : exception;

   --  A section or figure declared in a chapter's text.  It is numbered as if its row stood in the outline after the
   --  entry it is filed under.
   type Declared is record
      Written : Unbounded_String;      -- the id, with its slug if it has one
      Figure  : Boolean := False;
      Depth   : Positive := 1;
      In_Toc  : Boolean := True;
      Count   : Unbounded_String;      -- "|count:4A" on the declaring token ("" = the next number)
      Where   : Unbounded_String;      -- "file:line", for a message
   end record;
   package Declared_Vectors is new Ada.Containers.Vectors (Positive, Declared);
   package Declared_Maps is new Ada.Containers.Indefinite_Ordered_Maps
     (String, Declared_Vectors.Vector, "<", Declared_Vectors."=");

   --  Read, parse, and number an outline file.  Raises Outline_Error on any
   --  malformed line, duplicate uuid, or section before a chapter/division.
   function Load (Path : String) return Outline_Type;
   --  The same with the entries the text declares, keyed by the uuid of the row each follows.
   function Load (Path : String; Inserts : Declared_Maps.Map) return Outline_Type;

   --  An id may carry a slug, "id00042-memory-model".  The identity is the id alone: Canonical_Id takes a well-formed
   --  slug off (anything else comes back as it is, so that a message shows what was written), and Slug_Of gives it.
   function Canonical_Id (S : String) return String;
   function Slug_Of (S : String) return String;

   --  The letter a prefix word stands for: "chap" is "c", "sec" is "s", "ref" is "r" ...; anything else is itself.
   function Short_Prefix (Word : String) return String;

   --  True for a well-formed slug: parts of lower-case letters and digits joined by single "-".
   function Valid_Slug (S : String) return Boolean;

   --  Render an entry's designation ("Chapter 1", "I", "§3", a title).  The
   --  flags mirror render.py: Number_Only = 'n', Short_Form = 's'.
   function Display
     (E : Row; Number_Only : Boolean := False;
      Short_Form : Boolean := False;
      Path_Only  : Boolean := False;
      Own        : Boolean := False) return String;

   --  The number of an entry in its style, with its suffix: "iv", "b", "4A".
   function Number_Text (E : Row) return String;

   --  How an entry is named in a listing: its designation, a separator, its title ("Chapter 1: Intelligence Needs
   --  Bodies", "Appendix A: The Recovered Word"); a division, front matter or unlisted entry has no designation of its
   --  own and is its title; an entry whose designation is its title, or that has no title, is one of them.  The table
   --  of contents and the readme both use it, so a number is worked out in one place (Display), from the outline.
   function Heading
     (E : Row; Separator : String := ": "; With_Title : Boolean := True) return String;

   --  The two number formatters, exported for the token resolver's use in
   --  number-only and list forms.
   function Roman (N : Natural) return String;
   function Letter_Num (N : Natural) return String;
   function Format_Number (Style : Number_Style; N : Natural) return String;

end Outline;
