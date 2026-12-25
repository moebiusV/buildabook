--  materialize.ads — the per-file pass: substitute [[tokens]], plant page
--  markers after section headings, byte-identical
--  to render.py's materialize_file / split_long_tables.  Also: the escape \[[, the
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
      Markdown_Only : Boolean := False;   -- plain Markdown with real numbers: no page markers, no raw Typst
      Literal_Code  : Boolean := False;   -- [[ ]] inside fenced code and inline code spans is left as it is
   end record;

   --  A text is a run of Text_Seg (the literal text, with the escapes \[[ already turned into [[) and Token_Seg
   --  (the raw body of a [[...]] token) in order.  The scanner is the one place that knows what a token, an
   --  escape and a code span are.
   type Segment is record
      Is_Token : Boolean;
      Text     : Unbounded_String;   -- the literal text, or the token body between the braces
      Line     : Natural;            -- a token: the line (1-based) its [[ stands on
      Col      : Natural;            -- a token: the column (1-based) of its [[
      End_Line : Natural;            -- a token: the line its ]] stands on
      Heading  : Boolean;            -- a token inside a heading line (## to ######)
      Lead     : Boolean;            -- a token that begins its line (only blanks and * _ > before it)
      Code     : Boolean;            -- a [[r:]] token inside fenced code, a code span or a comment
   end record;
   package Segment_Vectors is new Ada.Containers.Vectors (Positive, Segment);

   --  Want_Text False leaves out the literal text (only the tokens, with their places, are wanted).
   function Scan (Text : String; Literal_Code : Boolean; Want_Text : Boolean := True) return Segment_Vectors.Vector;

   --  What a chapter's text holds that takes a number, in the order of the text: a definition ([[#name]]), or the
   --  token of a section or figure that the outline lists ([[s:id]] in a heading, [[f:id]] that begins a line).
   type Item is record
      Is_Def : Boolean;
      Name   : Unbounded_String;    -- the name, or the id of the listed entry
      Figure : Boolean := False;
      Depth  : Positive := 1;       -- a definition: 1 on ##, 2 on ### or a bold paragraph, 3 on #### ...
      Heading : Boolean := False;   -- it stands on a heading line
      Level   : Natural := 0;       -- the level of that heading (0: not a heading)
      Line   : Positive := 1;
   end record;
   package Item_Vectors is new Ada.Containers.Vectors (Positive, Item);

   --  True when some "[[" of the text is followed (blanks allowed) by Head: a quick look, so that a book without
   --  names is not read for them.
   function May_Open (Text, Head : String) return Boolean;

   --  [[#OLD]] and every [[r:OLD]], [[s:OLD]] and [[f:OLD]] written with NEW; Count says how many.  Code is left
   --  alone.
   function Rename (Text : String; Old_Name, New_Name : String; Count : out Natural) return Unbounded_String;

   --  True for a name a [[#name]] may have: a to z, 0 to 9 and "-", not starting with "-", and not shaped as an id.
   function Valid_Name (S : String) return Boolean;

   --  Text with each [[#name]] written as the token it stands for, [[s:name|def]] or [[f:name|def]]; Items (when
   --  wanted) says what was found.  Raises Text_Error for a definition that stands where nothing can be named.
   function Define (Text : String; Literal_Code : Boolean) return Unbounded_String;
   function Items_Of (Text : String; Literal_Code : Boolean) return Item_Vectors.Vector;

   --  The heading lines of a text ("# " to "###### "), outside fenced code and HTML comments: what follows the
   --  marks, with blanks and a closing run of # taken off.
   --  a text that cannot be read (it is not UTF-8)
   Text_Error : exception;

   type Heading_Line is record
      Level : Positive;
      Line  : Positive;            -- the line (1-based) it stands on
      Text  : Unbounded_String;
   end record;
   package Heading_Vectors is new Ada.Containers.Vectors (Positive, Heading_Line);

   --  Comments False reads a heading inside a comment like any other (only fenced code is left out).
   function Headings (Text : String; Comments : Boolean := True) return Heading_Vectors.Vector;

   --  The text of a source file as it is rendered: with the sections in outline order (and, for the plain
   --  Markdown copy, without the author's raw Typst).  The pre-scan of a set reads exactly this text, so that
   --  its places agree with the places the rendering finds.
   function Source_Text
     (R : Tokens.Resolver; Src_Path : String; Units : Str_Sets.Set; Opts : Options;
      Errors : in out Error_List; Warnings : in out Error_List) return Unbounded_String;

   --  Read Src_Path, put its sections in outline order (a warning each time that moves something), replace
   --  every [[…]] token, plant the page markers, and write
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

   --  Resolve every [[…]] token in Src_Path without writing anything,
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
