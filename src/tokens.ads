--  tokens.ads — the {{token}} resolver and TOC generator, the second half of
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

   type Resolver is record
      O          : Outline.Outline_Type;
      Anchor_Ids : Str_Sets.Set;   -- {{anchor:ID}} ids registered by the pre-pass
      Anchor_Vol : Str_Maps.Map;   -- the volume (uuid) each anchor is in; empty for a book without volumes
      Current_Vol : Unbounded_String;   -- the volume being rendered ("" = the book has none)
      Pages      : Page_Handling := Typst_Pages;
      Page_Map   : Str_Maps.Map;   -- id -> page, of every volume (read from the page maps of earlier PDF builds)
      Plain      : Boolean := False;   -- the plain Markdown copy: anchors vanish, no raw Typst is ever written
   end record;

   --  A warning that the last Resolve call left (a page of another volume that is not yet known); "" = none.
   --  Reading it clears it.
   function Take_Warning return String;

   --  How many page references to another volume have been resolved since the last reset (the build repeats a
   --  set of volumes until their page maps settle, and needs to know whether any reference depends on them).
   function Foreign_Page_Refs return Natural;
   procedure Reset_Foreign_Page_Refs;

   --  Resolve the body of a {{…}} token (the text between the braces, raw).
   --  Raises Tokens_Error on any unresolvable or mistyped token.
   function Resolve (R : Resolver; Token_Body : String) return String;

   --  Build the Table of Contents from outline row order, in the markdown form
   --  render.py emits (parts bold, chapters/appendix/division as list items).
   function Generate_Toc (R : Resolver; All_Volumes : Boolean := False) return String;

   --  render.py's join_and: "a", "a and b", "a, b, and c".
   function Join_And (Items : Str_Vectors.Vector) return String;

end Tokens;
