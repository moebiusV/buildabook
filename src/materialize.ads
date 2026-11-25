--  materialize.ads — the per-file pass: substitute {{tokens}}, plant page
--  markers after section headings, and split oversized tables, byte-identical
--  to render.py's materialize_file / split_long_tables.  Also: the escape \{{, the
--  literal-code rule, the plain Markdown mode, and the check that the sections of a
--  chapter stand in outline order.

with Ada.Containers.Indefinite_Ordered_Sets;
with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Tokens;

package Materialize is

   use Ada.Strings.Unbounded;

   package Error_Vectors is new Ada.Containers.Vectors
     (Positive, Unbounded_String);
   subtype Error_List is Error_Vectors.Vector;

   package Str_Sets is new Ada.Containers.Indefinite_Ordered_Sets (String);

   --  How a file is written.
   type Options is record
      Markdown_Only : Boolean := False;   -- plain Markdown with real numbers: no page markers, no raw Typst, no table splitting
      Literal_Code  : Boolean := False;   -- {{ }} inside fenced code and inline code spans is left as it is
   end record;

   --  A text is a run of Text_Seg (the literal text, with the escapes \{{ already turned into {{) and Token_Seg
   --  (the raw body of a {{...}} token) in order.  The scanner is the one place that knows what a token, an
   --  escape and a code span are.
   type Segment is record
      Is_Token : Boolean;
      Text     : Unbounded_String;   -- the literal text, or the token body between the braces
      Line     : Natural;            -- a token: the line (1-based) its {{ stands on
      End_Line : Natural;            -- a token: the line its }} stands on
      Heading  : Boolean;            -- a token inside a heading line (## to ######)
      Lead     : Boolean;            -- a token that begins its line (only blanks and * _ > before it)
   end record;
   package Segment_Vectors is new Ada.Containers.Vectors (Positive, Segment);

   function Scan (Text : String; Literal_Code : Boolean) return Segment_Vectors.Vector;

   --  Enforce the no-giant-tables rule: split any markdown table with more
   --  than Max_Rows data rows, repeating the header row for each part.
   --  Max_Rows <= 0 disables splitting.
   function Split_Long_Tables (Text : String; Max_Rows : Natural) return String;

   --  Read Src_Path, put its sections in outline order (a warning each time that moves something), replace
   --  every {{…}} token, plant the page markers, split oversized tables (unless Opts.Markdown_Only), and write
   --  Dst_Path.  Units are the uuids of the outline entries whose text this file is (the parents of its
   --  sections).  Appends one entry per unresolvable token to Errors and one per warning to Warnings.
   procedure Materialize_File
     (R        : Tokens.Resolver;
      Src_Path : String;
      Dst_Path : String;
      Units    : Str_Sets.Set;
      Opts     : Options;
      Errors   : in out Error_List;
      Warnings : in out Error_List);

   --  The same with no unit, the defaults, and the warnings dropped (the form the tests use).
   procedure Materialize_File
     (R        : Tokens.Resolver;
      Src_Path : String;
      Dst_Path : String;
      Errors   : in out Error_List);

   --  Resolve every {{…}} token in Src_Path without writing anything,
   --  appending one "path:line: message" entry to Errors per unresolvable
   --  token.  Used by `buildabook check` to validate before emitting.
   procedure Check_File
     (R        : Tokens.Resolver;
      Src_Path : String;
      Units    : Str_Sets.Set;
      Opts     : Options;
      Errors   : in out Error_List;
      Warnings : in out Error_List);

   procedure Check_File
     (R        : Tokens.Resolver;
      Src_Path : String;
      Errors   : in out Error_List);

end Materialize;
