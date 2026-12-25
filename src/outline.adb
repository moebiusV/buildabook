--  outline.adb — the numbering engine.  A faithful port of render.py's
--  Outline class (its _parse, _apply_directive, display, and the number
--  formatters) so buildabook's designations and TOC match render.py's byte
--  for byte.

with Files;
with Ada.Strings.Fixed;

with Outline_Grammar;
with Outline_Grammar.Parser;
with Outline_Off_Grammar;
with Outline_Off_Grammar.Parser;

package body Outline is

   use type Outline_Grammar.Hyper_content_Access;
   use type Outline_Grammar.Hyper_directive_Access;
   use type Outline_Grammar.Hyper_name_Type;

   --  UTF-8 encoding of U+00A7 SECTION SIGN (§), written as explicit bytes so
   --  the source encoding can never turn it into a single Latin-1 byte.
   Section_Sign : constant String :=
     Character'Val (16#C2#) & Character'Val (16#A7#);

   -- ── raw file read ────────────────────────────────────────────────────────

   function Read_File (Path : String) return String is
   begin
      return Files.Read (Path);
   end Read_File;

   -- ── small text helpers ───────────────────────────────────────────────────

   function Is_Space (C : Character) return Boolean is
   begin
      return C = ' ' or else C = Character'Val (9)   -- HTAB
        or else C = Character'Val (11)               -- VT
        or else C = Character'Val (12);              -- FF
   end Is_Space;

   --  Python str.strip() on the outline's character set: strip leading and
   --  trailing SP/HTAB/VT/FF.
   function Strip (S : Unbounded_String) return Unbounded_String is
      Str   : constant String := To_String (S);
      First : Natural := Str'First;
      Last  : Natural := Str'Last;
   begin
      while First <= Last and then Is_Space (Str (First)) loop
         First := First + 1;
      end loop;
      while Last >= First and then Is_Space (Str (Last)) loop
         Last := Last - 1;
      end loop;
      if First > Last then
         return Null_Unbounded_String;
      end if;
      return To_Unbounded_String (Str (First .. Last));
   end Strip;

   function Dec (N : Natural) return String is
   begin
      return Ada.Strings.Fixed.Trim (Natural'Image (N), Ada.Strings.Left);
   end Dec;

   function To_Lower (S : String) return String is
      Result : String (S'Range);
   begin
      for I in S'Range loop
         if S (I) in 'A' .. 'Z' then
            Result (I) := Character'Val (Character'Pos (S (I)) + 32);
         else
            Result (I) := S (I);
         end if;
      end loop;
      return Result;
   end To_Lower;

   -- ── number formatters (render.py roman / letter_num / fmt_num) ──────────

   function Roman (N : Natural) return String is
      X      : Natural := N;
      Result : Unbounded_String;
      type RV is record
         Val : Natural;
         Num : String (1 .. 2);
         Len : Natural;
      end record;
      Vals : constant array (Positive range <>) of RV :=
        [(1000, "M ", 1), (900, "CM", 2), (500, "D ", 1), (400, "CD", 2),
         (100,  "C ", 1), (90,  "XC", 2), (50,  "L ", 1), (40,  "XL", 2),
         (10,   "X ", 1), (9,   "IX", 2), (5,   "V ", 1), (4,   "IV", 2),
         (1,    "I ", 1)];
   begin
      if N = 0 then
         return "0";
      end if;
      for I in Vals'Range loop
         while X >= Vals (I).Val loop
            Append (Result, Vals (I).Num (1 .. Vals (I).Len));
            X := X - Vals (I).Val;
         end loop;
      end loop;
      return To_String (Result);
   end Roman;

   function Letter_Num (N : Natural) return String is
   begin
      if N = 0 then
         return "0";
      end if;
      --  A .. Z, then AA, BB .. ZZ, AAA: as laws and word processors letter
      return (1 .. (N - 1) / 26 + 1 => Character'Val (Character'Pos ('A') + (N - 1) mod 26));
   end Letter_Num;

   function Format_Number (Style : Number_Style; N : Natural) return String is
   begin
      case Style is
         when Arabic      => return Dec (N);
         when Roman       => return Roman (N);
         when Roman_Lower => return To_Lower (Roman (N));
         when Letter      => return Letter_Num (N);
         when Letter_Lower => return To_Lower (Letter_Num (N));
         when No_Number   => return "";
      end case;
   end Format_Number;

   -- ── prefix / kind ────────────────────────────────────────────────────────

   function Prefix_Char (P : Outline_Grammar.Hyper_prefix_Type) return Character is
      S : constant String := Short_Prefix (To_String (P));
   begin
      if S'Length /= 1 then
         raise Outline_Error with "bad prefix";
      end if;
      return S (S'First);
   end Prefix_Char;

   function Short_Prefix (Word : String) return String is
   begin
      return (if    Word = "chap" then "c" elsif Word = "part" then "p" elsif Word = "sec" then "s"
              elsif Word = "fig" then "f" elsif Word = "div" then "d" elsif Word = "front" then "n"
              elsif Word = "unlisted" then "u" elsif Word = "vol" then "v" elsif Word = "ref" then "r"
              else Word);
   end Short_Prefix;

   --  the a: kind was dropped: an appendix is a chapter with another label, style and count
   Gone_A : constant String :=
     "the a: kind is gone: an appendix is a chapter; write c: rows after c:label:Appendix|App, c:number:letter and "
     & "c:count:1 (tools/a2c.py ports a book)";

   function Kind_Of (Ch : Character) return Kind is
   begin
      case Ch is
         when 'c' => return Chapter;
         when 'p' => return Part;
         when 'a' => raise Outline_Error with Gone_A;
         when 'd' => return Division;
         when 'n' => return Front_Matter;
         when 'u' => return Unlisted;
         when 's' => return Section;
         when 'v' => return Volume;
         when 'f' => return Figure;
         when others => raise Outline_Error with "unknown prefix '" & Ch & "'";
      end case;
   end Kind_Of;

   type Prefix_Id is (C_Id, P_Id, D_Id, N_Id, U_Id, S_Id, V_Id, F_Id);

   function Prefix_Id_Of (Ch : Character) return Prefix_Id is
   begin
      case Ch is
         when 'c' => return C_Id;
         when 'p' => return P_Id;
         when 'a' => raise Outline_Error with Gone_A;
         when 'd' => return D_Id;
         when 'n' => return N_Id;
         when 'u' => return U_Id;
         when 's' => return S_Id;
         when 'v' => return V_Id;
         when 'f' => return F_Id;
         when others => raise Outline_Error with "unknown prefix '" & Ch & "'";
      end case;
   end Prefix_Id_Of;

   function Default_Label (Ch : Character) return Unbounded_String is
   begin
      case Ch is
         when 'c' => return To_Unbounded_String ("Chapter");
         when 'p' => return To_Unbounded_String ("Part");
         when 'v' => return To_Unbounded_String ("Volume");
         when 'f' => return To_Unbounded_String ("Figure");
         when others => return Null_Unbounded_String;
      end case;
   end Default_Label;

   function Default_Short (Ch : Character; Label : Unbounded_String)
     return Unbounded_String is
   begin
      case Ch is
         when 'c' => return To_Unbounded_String ("Ch");
         when 'p' => return To_Unbounded_String ("Pt");
         when 'v' => return To_Unbounded_String ("Vol");
         when 'f' => return To_Unbounded_String ("Fig");
         when others => return Label;
      end case;
   end Default_Short;

   function Default_Number (Kid : Kind) return Number_Style is
   begin
      case Kid is
         when Chapter   => return Arabic;
         when Part      => return Roman;
         when Section   => return Arabic;
         when Volume | Figure => return Arabic;
         when Division | Front_Matter | Unlisted => return No_Number;
      end case;
   end Default_Number;

   -- ── directive state ──────────────────────────────────────────────────────

   type State is record
      Has_Label      : Boolean := False;
      Label          : Unbounded_String;
      Has_Short      : Boolean := False;
      Short          : Unbounded_String;
      Has_Number     : Boolean := False;
      Number         : Number_Style := Arabic;
      Has_Next       : Boolean := False;
      Next           : Natural := 0;
      Next_Suffix    : Unbounded_String;
      Format         : Unbounded_String;   -- s only: how this depth's number joins the path, "%" standing for it ("" = ".%")
      Own_Heading    : Boolean := False;   -- s only
      Suppress_Title : Boolean := False;
      No_Toc         : Boolean := False;
      Root_Chapter   : Boolean := False;   -- s and f: the path begins with the number of the unit (chapter, appendix ...): "§3.7", "Figure 5.1"
      Has_Prefix     : Boolean := False;   -- s only: the sign shown before the path of an unlabelled section
      Prefix         : Unbounded_String;
   end record;

   --  the state of a prefix, and for sections (s) of each depth 1 .. 9; the other prefixes use depth 1
   subtype Depth_Range is Positive range 1 .. 9;
   type State_Array is array (Prefix_Id, Depth_Range) of State;

   function Depth_Of (T : Unbounded_String) return Natural is
      S : constant String := To_String (T);
   begin
      if S'Length = 1 and then S (S'First) in '1' .. '9' then
         return Character'Pos (S (S'First)) - Character'Pos ('0');
      end if;
      return 0;      --  no digit written
   end Depth_Of;

   function Style_Of (Value : String) return Number_Style is
   begin
      if Value = "arabic" or else Value = "arab" then
         return Arabic;
      elsif Value = "roman" then
         return Roman;
      elsif Value = "roman-lower" then
         return Roman_Lower;
      elsif Value = "letter" then
         return Letter;
      elsif Value = "letter-lower" then
         return Letter_Lower;
      elsif Value = "none" then
         return No_Number;
      else
         raise Outline_Error with "unknown number style '" & Value & "'";
      end if;
   end Style_Of;

   --  "7", "4A", "12.1": the number to count from, and what is written after it
   procedure Split_Count (V : String; N : out Natural; Suffix : out Unbounded_String; Ok : out Boolean) is
      K : Natural := V'First;
   begin
      N := 0;
      Suffix := Null_Unbounded_String;
      while K <= V'Last and then V (K) in '0' .. '9' loop
         K := K + 1;
      end loop;
      Ok := K > V'First and then K - V'First <= 9
        and then (for all C of V (K .. V'Last) => C in '0' .. '9' | 'a' .. 'z' | 'A' .. 'Z' | '.' | '-');
      if Ok then
         N := Natural'Value (V (V'First .. K - 1));
         Suffix := To_Unbounded_String (V (K .. V'Last));
      end if;
   end Split_Count;

   procedure Apply_Directive
     (St : in out State; Name : Outline_Grammar.Hyper_name_Type;
      Value : Unbounded_String) is
      V    : constant String := To_String (Value);
      Pipe : Natural;
   begin
      case Name is
         when Outline_Grammar.Hyper_name_Label =>
            Pipe := Ada.Strings.Fixed.Index (V, "|");
            if Pipe /= 0 then
               St.Has_Label := True;
               St.Label := Strip (To_Unbounded_String (V (V'First .. Pipe - 1)));
               St.Has_Short := True;
               St.Short := Strip (To_Unbounded_String (V (Pipe + 1 .. V'Last)));
            else
               St.Has_Label := True;
               St.Label := Value;
               St.Has_Short := True;
               St.Short := Value;
            end if;
         when Outline_Grammar.Hyper_name_Number =>
            St.Has_Number := True;
            St.Number := Style_Of (V);
         when Outline_Grammar.Hyper_name_Count =>
            declare
               Ok : Boolean;
            begin
               Split_Count (V, St.Next, St.Next_Suffix, Ok);
               if not Ok then
                  raise Outline_Error with "count requires a number (7, 4A, 12.1), got '" & V & "'";
               end if;
               St.Has_Next := True;
            end;
         when Outline_Grammar.Hyper_name_Format =>
            if Ada.Strings.Fixed.Count (V, "%") /= 1 then
               raise Outline_Error with "format takes one % where the number goes, such as (%) or .%, got '" & V & "'";
            end if;
            St.Format := Value;
         when Outline_Grammar.Hyper_name_Heading =>
            if V = "own" then
               St.Own_Heading := True;
            elsif V = "path" then
               St.Own_Heading := False;
            else
               raise Outline_Error with "heading takes own or path, got '" & V & "'";
            end if;
         when Outline_Grammar.Hyper_name_Default =>
            if V = "label" then
               St.Has_Label := False;
               St.Has_Short := False;
            elsif V = "number" then
               St.Has_Number := False;
            elsif V = "count" then
               St.Next := 1;
               St.Next_Suffix := Null_Unbounded_String;
               St.Has_Next := True;
            elsif V = "format" then
               St.Format := Null_Unbounded_String;
            elsif V = "heading" then
               St.Own_Heading := False;
            elsif V = "title" then
               St.Suppress_Title := False;
            elsif V = "toc" then
               St.No_Toc := False;
            elsif V = "root" then
               St.Root_Chapter := False;
            elsif V = "prefix" then
               St.Has_Prefix := False;
            else
               raise Outline_Error with
                 "default takes label/number/count/title/toc/root/prefix/format/heading, got '" & V & "'";
            end if;
         when Outline_Grammar.Hyper_name_Root =>
            --  s:root:chapter makes the path of the sections that follow begin with the number of
            --  their chapter ("§3.7": the 7th section, counted from there, of chapter 3);
            --  s:root:section (the default) starts it at the section's own counter ("§7")
            --  chapter (or unit): begins with the number of the unit the entry is in (chapter, appendix, part);
            --  section (or book): starts at the entry's own counter
            if V = "chapter" or else V = "unit" then
               St.Root_Chapter := True;
            elsif V = "section" or else V = "book" then
               St.Root_Chapter := False;
            else
               raise Outline_Error with "root takes chapter, unit, section or book, got '" & V & "'";
            end if;
         when Outline_Grammar.Hyper_name_Hyper_prefix =>
            --  the sign before the path of an unlabelled section: s:prefix:Section gives "Section 6.14.9",
            --  s:prefix: (empty) gives "6.14.9"; the default is "§"
            St.Has_Prefix := True;
            St.Prefix := Value;
         when Outline_Grammar.Hyper_name_None =>
            if V = "label" then
               St.Has_Label := True;
               St.Label := Null_Unbounded_String;
               St.Has_Short := True;
               St.Short := Null_Unbounded_String;
            elsif V = "number" then
               St.Has_Number := True;
               St.Number := No_Number;
            elsif V = "title" then
               St.Suppress_Title := True;
            elsif V = "toc" then
               St.No_Toc := True;
            elsif V = "prefix" then
               St.Has_Prefix := True;
               St.Prefix := Null_Unbounded_String;
            else
               raise Outline_Error with
                 "none takes label/number/title/toc/prefix, got '" & V & "'";
            end if;
      end case;
   end Apply_Directive;

   -- ── the directive value: free text to end of line ───────────────────────

   function Value_Text (V : Outline_Grammar.Hyper_value_Type) return Unbounded_String is
   begin
      return V;
   end Value_Text;

   function Title_Of (C : Outline_Grammar.Hyper_content_Type) return Unbounded_String is
      T : constant Unbounded_String := C.Hyper_content_2;
   begin
      return Strip (T);
   end Title_Of;

   -- ── ids and slugs ────────────────────────────────────────────────────────

   function Valid_Slug (S : String) return Boolean is
   begin
      if S = "" or else S (S'First) = '-' or else S (S'Last) = '-' then
         return False;
      end if;
      for K in S'Range loop
         if S (K) not in 'a' .. 'z' | '0' .. '9' | '-' or else (S (K) = '-' and then S (K - 1) = '-') then
            return False;
         end if;
      end loop;
      return True;
   end Valid_Slug;

   --  the position of the "-" that starts a well-formed slug, or 0
   function Slug_Dash (S : String) return Natural is
      K : Natural := S'First + 2;
   begin
      if S'Length < 5 or else S (S'First .. S'First + 1) /= "id" then
         return 0;
      end if;
      while K <= S'Last and then S (K) in '0' .. '9' loop
         K := K + 1;
      end loop;
      if K = S'First + 2 or else K >= S'Last or else S (K) /= '-' or else not Valid_Slug (S (K + 1 .. S'Last)) then
         return 0;
      end if;
      return K;
   end Slug_Dash;

   function Canonical_Id (S : String) return String is
      D : constant Natural := Slug_Dash (S);
   begin
      return (if D = 0 then S else S (S'First .. D - 1));
   end Canonical_Id;

   function Slug_Of (S : String) return String is
      D : constant Natural := Slug_Dash (S);
   begin
      return (if D = 0 then "" else S (D + 1 .. S'Last));
   end Slug_Of;

   -- ── Load ─────────────────────────────────────────────────────────────────


   function Load (Path : String) return Outline_Type is
      None : Declared_Maps.Map;
   begin
      return Load (Path, None);
   end Load;

   function Load (Path : String; Inserts : Declared_Maps.Map) return Outline_Type is
      Tree : Outline_Grammar.Hyper_outline_Type;
      R    : Outline_Type;

      Sts        : State_Array;
      Counters   : array (Prefix_Id) of Natural := [others => 0];
      --  render.py keeps section_counters as a map keyed by the current parent,
      --  but only the current parent is ever read or written, so a single
      --  counter reset at each chapter/division/unlisted boundary is equivalent.
      Current_Parent  : Unbounded_String;   -- "" = none

      --  NESTED SECTIONS (DESIGN-NESTING.md): a counter, a style and a "has a label" flag for each
      --  depth 1 .. 9; Layer is the depth a bare s: takes (moved by s+ and s-); Last_Depth is the depth
      --  of the section just before (0 at the start of a chapter).  A new section may be at most one
      --  layer deeper than the one before it.  All of it restarts at each chapter, division,
      --  front-matter or unlisted entry.
      Sec_Count   : array (Depth_Range) of Natural := [others => 0];
      Sec_Style   : array (Depth_Range) of Number_Style := [others => Arabic];
      Sec_Labeled : array (Depth_Range) of Boolean := [others => False];
      Sec_Suffix  : array (Depth_Range) of Unbounded_String;
      Sec_Format  : array (Depth_Range) of Unbounded_String;
      Sec_Root    : array (Depth_Range) of Boolean := [others => False];   --  the root:chapter in force when the depth's section was made
      Root_Txt    : Unbounded_String;   -- the number of the unit (chapter, appendix, part) the entry is in, in its own style: "3", "A", "II"; "" for a division, front matter, unlisted
      Cur_Vol     : Unbounded_String;   -- the uuid of the volume the entry is in ("" before the first v: row)
      Fig_Count   : Natural := 0;       -- the figure counter
      Fig_Unit    : Unbounded_String;   -- the unit the figure counter was last used in (it restarts at a new unit when root:chapter is in force)
      Layer       : Depth_Range := 1;
      Any_Suffix  : Unbounded_String;
      Next_Any    : Natural := 0;       -- s:count:N, no depth written: the number of the next section, whatever its depth (0 = none pending)
      Last_Depth  : Natural := 0;

      procedure Reset_Sections is
      begin
         Sec_Count := [others => 0];
         Sec_Labeled := [others => False];
         Sec_Suffix := [others => Null_Unbounded_String];
         Sec_Format := [others => Null_Unbounded_String];
         Layer := 1;
         Last_Depth := 0;
      end Reset_Sections;

      procedure Add_Row (E : Row; Key : String) is
      begin
         if R.By_Uuid.Contains (Key) then
            raise Outline_Error with "duplicate UUID: " & Key;
         end if;
         R.Rows.Append (E);
         R.By_Uuid.Insert (Key, Positive (R.Rows.Length));
      end Add_Row;

      procedure Add_Content
        (Ch : Character; Written : String; Dg : Natural; Title : Unbounded_String; I : Positive;
         Named : Boolean := False; In_Toc : Boolean := True; Where : String := ""; Count : String := "") is
                  Kid  : constant Kind := Kind_Of (Ch);
                  Uuid : constant String := Canonical_Id (Written);
                  --  the depth of a section: the digit written, else the current layer (a bare s:)
                  Sec_D : constant Depth_Range := (if Ch = 's' then (if Dg = 0 then Layer else Dg) else 1);
                  St   : State renames Sts (Prefix_Id_Of (Ch), Sec_D);

                  E     : Row;
                  Label : Unbounded_String;
                  Key   : Unbounded_String;
               begin
                  if Dg /= 0 and then Ch /= 's' then
                     raise Outline_Error with
                       Path & ":" & Dec (I) & ": a depth digit belongs to s only: " & Ch & Dec (Dg) & ":" & Uuid;
                  end if;
                  --  what is left after the slug is taken off is the id: letters or a lone "-" mean a bad slug
                  if (for some K in Uuid'First + 2 .. Uuid'Last => Uuid (K) not in '0' .. '9') then
                     raise Outline_Error with
                       Path & ":" & Dec (I) & ": bad id or slug '" & Written
                       & "' (idNNNNN, or idNNNNN-slug: lower-case letters and digits, joined by single '-')";
                  end if;

                  Label := (if St.Has_Label then St.Label
                            else Default_Label (Ch));

                  E := (Token          => To_Unbounded_String (Ch & ':' & Uuid),
                        K              => Kid,
                        Uuid           => To_Unbounded_String (Uuid),
                        Slug           => To_Unbounded_String (Slug_Of (Written)),
                        Title          => Title,
                        Parent         => Null_Unbounded_String,
                        N              => 0,
                        Has_N          => False,
                        Suffix         => Null_Unbounded_String,
                        Own_Heading    => Ch = 's' and then St.Own_Heading,
                        Own            => Null_Unbounded_String,
                        Label          => Label,
                        Short          => (if St.Has_Short then St.Short
                                          else Default_Short (Ch, Label)),
                        Style          => (if St.Has_Number then St.Number
                                          else Default_Number (Kid)),
                        Suppress_Title => St.Suppress_Title,
                        Toc            => In_Toc and then not St.No_Toc,
                        Depth          => 1,
                        Path           => Null_Unbounded_String,
                        Sec_Prefix     => (if St.Has_Prefix then St.Prefix else To_Unbounded_String (Section_Sign)),
                        Volume         => Null_Unbounded_String,
                        Line           => (if Named then 0 else I),
                        Named          => Named);

                  --  a section or figure declared in the text says its number on its own token
                  if Count /= "" then
                     declare
                        Ok : Boolean;
                     begin
                        Split_Count (Count, St.Next, St.Next_Suffix, Ok);
                        if not Ok then
                           raise Outline_Error with Where & ": count requires a number (7, 4A, 12.1), got '" & Count & "'";
                        end if;
                        St.Has_Next := True;
                     end;
                  end if;

                  case Kid is
                     when Chapter | Part | Volume =>
                        declare
                           N : Natural;
                        begin
                           if St.Has_Next then
                              N := St.Next;
                              E.Suffix := St.Next_Suffix;
                              St.Has_Next := False;   -- one-shot
                           else
                              N := Counters (Prefix_Id_Of (Ch)) + 1;
                           end if;
                           Counters (Prefix_Id_Of (Ch)) := N;
                           E.N := N;
                           E.Has_N := True;
                           if Kid = Volume then
                              --  a volume starts the numbering of chapters, parts and appendices again, and is no parent of sections
                              Cur_Vol := E.Uuid;
                              R.Has_Volumes := True;
                              Counters (C_Id) := 0;
                              Counters (P_Id) := 0;
                              Current_Parent := Null_Unbounded_String;
                              Root_Txt := Null_Unbounded_String;
                              Reset_Sections;
                           else
                              --  a chapter, an appendix and a part are parents of sections: the section counters restart at
                              --  them, and the path of a section can begin with their own number or letter ("A.1.2")
                              Current_Parent := E.Uuid;
                              Root_Txt := (if E.Style = No_Number then Null_Unbounded_String
                                           else To_Unbounded_String (Number_Text (E)));
                              Reset_Sections;
                           end if;
                        end;
                     when Division | Front_Matter | Unlisted =>
                        E.Label := Null_Unbounded_String;
                        E.Short := Null_Unbounded_String;
                        E.Style := No_Number;
                        if Kid = Unlisted then
                           E.Toc := False;
                        end if;
                        Current_Parent := E.Uuid;
                        Root_Txt := Null_Unbounded_String;
                        Reset_Sections;
                     when Figure =>
                        if Length (Current_Parent) = 0 then
                           raise Outline_Error with
                             Path & ":" & Dec (I) & ": figure " & To_String (E.Token) &
                             " appears before any chapter, appendix, part, division, front-matter, or unlisted entry";
                        end if;
                        E.Parent := Current_Parent;
                        if St.Root_Chapter and then Fig_Unit /= Current_Parent then
                           Fig_Count := 0;         --  a new unit: the figures count from 1 again
                        end if;
                        Fig_Unit := Current_Parent;
                        if St.Has_Next then
                           E.N := St.Next;
                           E.Suffix := St.Next_Suffix;
                           St.Has_Next := False;   -- one-shot
                        else
                           E.N := Fig_Count + 1;
                        end if;
                        E.Has_N := True;
                        Fig_Count := E.N;
                        E.Path := To_Unbounded_String
                          ((if St.Root_Chapter and then Length (Root_Txt) > 0 then To_String (Root_Txt) & "." else "")
                           & Number_Text (E));
                     when Section =>
                        if Length (Current_Parent) = 0 then
                           raise Outline_Error with
                             "section " & To_String (E.Token) &
                             " appears before any chapter, division, front-matter, or unlisted entry";
                        end if;
                        E.Parent := Current_Parent;
                        --  the one-layer rule: at most one layer deeper than the section before it
                        if Sec_D > Last_Depth + 1 then
                           raise Outline_Error with
                             (if Named then Where else Path & ":" & Dec (I)) & ": section " & To_String (E.Token) & " is depth " & Dec (Sec_D)
                             & " but " & (if Last_Depth = 0 then "no section comes before it in this chapter"
                                          else "the section before it is depth " & Dec (Last_Depth))
                             & "; a section may go only one layer deeper at a time (add a depth-"
                             & Dec (Last_Depth + 1) & " section, or use s" & Dec (Last_Depth + 1) & ")";
                        end if;
                        if Next_Any > 0 and then Count = "" then
                           E.N := Next_Any;
                           E.Suffix := Any_Suffix;
                           Next_Any := 0;          -- one-shot
                        elsif St.Has_Next then
                           E.N := St.Next;
                           E.Suffix := St.Next_Suffix;
                           St.Has_Next := False;   -- one-shot, as for the other kinds
                        else
                           E.N := Sec_Count (Sec_D) + 1;
                        end if;
                        E.Has_N := True;
                        E.Depth := Sec_D;
                        Sec_Count (Sec_D) := E.N;
                        for K in Sec_D + 1 .. Depth_Range'Last loop
                           Sec_Count (K) := 0;      --  a new section restarts every depth below it
                        end loop;
                        Sec_Style (Sec_D) := E.Style;
                        Sec_Suffix (Sec_D) := E.Suffix;
                        Sec_Format (Sec_D) := St.Format;
                        Sec_Labeled (Sec_D) := Length (E.Label) > 0;
                        Sec_Root (Sec_D) := St.Root_Chapter;
                        Layer := Sec_D;
                        Last_Depth := Sec_D;
                        if Sec_D > 1 then
                           R.Nested := True;
                        end if;
                        --  the path: the numbers of the depths after the nearest LABELLED ancestor, down to this one
                        declare
                           Start : Positive := 1;
                           P     : Unbounded_String;
                        begin
                           for K in reverse 1 .. Sec_D - 1 loop
                              if Sec_Labeled (K) then
                                 Start := K + 1;
                                 exit;
                              end if;
                           end loop;
                           if Length (E.Label) > 0 then
                              Start := Sec_D;
                           end if;
                           if Sec_Root (Start) and then Length (E.Label) = 0 and then Length (Root_Txt) > 0 then
                              Append (P, To_String (Root_Txt));      --  a unit without a number (a division) gives no root
                           end if;
                           for K in Start .. Sec_D loop
                              declare
                                 Num : constant String :=
                                   Format_Number (Sec_Style (K), Sec_Count (K)) & To_String (Sec_Suffix (K));
                                 F   : constant String := To_String (Sec_Format (K));
                                 Mark : constant Natural := Ada.Strings.Fixed.Index (F, "%");
                                 Part : constant String :=
                                   (if Mark = 0 then Num else F (F'First .. Mark - 1) & Num & F (Mark + 1 .. F'Last));
                              begin
                                 if Mark = 0 and then Length (P) > 0 then
                                    Append (P, ".");
                                 end if;
                                 Append (P, Part);
                                 if K = Sec_D then
                                    E.Own := To_Unbounded_String (Part);
                                 end if;
                              end;
                           end loop;
                           E.Path := P;
                        end;
                  end case;

                  E.Volume := Cur_Vol;
                  Key := E.Uuid;

                  Add_Row (E, To_String (Key));
      end Add_Content;

   begin
      for K in Depth_Range loop
         Sts (F_Id, K).Root_Chapter := True;      --  figures are numbered 5.1, 5.2 within their unit unless f:root:book
      end loop;
      Tree := Outline_Grammar.Parser.Parse_Text (Read_File (Path) & ASCII.LF);
      --  the rows with "#" in front, which the outline reads as comments: what they name is left out
      declare
         Off : constant Outline_Off_Grammar.Hyper_file_Type :=
           Outline_Off_Grammar.Parser.Parse_Text (Read_File (Path) & ASCII.LF);
      begin
         for L of Off loop
            for Row of L.Hyper_line_1 loop
               R.Excluded.Include (Canonical_Id (To_String (Row.Hyper_uuid)), 1);
            end loop;
         end loop;
      end;

      --  a line is an entry or nothing (a blank or comment line); the file text
      --  gets a final LF so that a last line without one parses
      for I in 1 .. Natural (Tree.Length) loop
       for J in 1 .. Natural (Tree (I).Hyper_line_1.Length) loop
         declare
            EG : Outline_Grammar.Hyper_entry_Type renames Tree (I).Hyper_line_1 (J).all;
         begin
            if EG.Hyper_directive /= null then
               declare
                  D : Outline_Grammar.Hyper_directive_Type renames EG.Hyper_directive.all;
                  Dg : constant Natural := Depth_Of (D.Hyper_directive_1);
                  Pc : constant Character := Prefix_Char (D.Hyper_prefix);
                  Pid : constant Prefix_Id := Prefix_Id_Of (Pc);
               begin
                  if Dg /= 0 and then Pc /= 's' then
                     raise Outline_Error with
                       Path & ":" & Dec (I) & ": a depth digit belongs to s only: " & Pc & Character'Val (Character'Pos ('0') + Dg) & ":";
                  end if;
                  if Pc = 's' and then Dg = 0 and then D.Hyper_tail.all.Hyper_name = Outline_Grammar.Hyper_name_Count then
                     --  s:count:N numbers the NEXT section, at whatever depth it comes
                     declare
                        V  : constant String := To_String (Strip (Value_Text (D.Hyper_tail.all.Hyper_value)));
                        Ok : Boolean;
                     begin
                        Split_Count (V, Next_Any, Any_Suffix, Ok);
                        if not Ok then
                           raise Outline_Error with
                             Path & ":" & Dec (I) & ": count requires a number (7, 4A, 12.1), got '" & V & "'";
                        end if;
                     end;
                  elsif Pc = 's' and then Dg = 0 and then D.Hyper_tail.all.Hyper_name = Outline_Grammar.Hyper_name_Default
                    and then To_String (Strip (Value_Text (D.Hyper_tail.all.Hyper_value))) = "count"
                  then
                     Next_Any := 1;
                     Any_Suffix := Null_Unbounded_String;
                  elsif Pc = 's' and then Dg = 0 then
                     for K in Depth_Range loop       --  s:directive: every depth from here on
                        Apply_Directive (Sts (Pid, K), D.Hyper_tail.all.Hyper_name,
                                         Strip (Value_Text (D.Hyper_tail.all.Hyper_value)));
                     end loop;
                  else
                     Apply_Directive (Sts (Pid, (if Dg = 0 then 1 else Dg)), D.Hyper_tail.all.Hyper_name,
                                      Strip (Value_Text (D.Hyper_tail.all.Hyper_value)));
                  end if;
               end;
            elsif Length (EG.Hyper_shift) > 0 then
               --  s+ / s-: go down or up one layer of sections, numbering nothing
               declare
                  Sh : constant String := To_String (EG.Hyper_shift);
               begin
                  if Sh not in "s+" | "s-" | "sec+" | "sec-" then
                     raise Outline_Error with Path & ":" & Dec (I) & ": not an outline line: " & Sh;
                  end if;
                  if Length (Current_Parent) = 0 then
                     raise Outline_Error with Path & ":" & Dec (I) & ": " & Sh & " appears before any chapter, division, front-matter, or unlisted entry";
                  end if;
                  if Sh (Sh'Last) = '+' then
                     if Last_Depth < Layer then
                        raise Outline_Error with
                          Path & ":" & Dec (I) & ": s+ needs a section at layer " & Dec (Layer) & " just above it to go under; "
                          & "a layer may be opened only one at a time";
                     end if;
                     if Layer = Depth_Range'Last then
                        raise Outline_Error with Path & ":" & Dec (I) & ": s+ goes deeper than layer " & Dec (Depth_Range'Last);
                     end if;
                     Layer := Layer + 1;
                     R.Nested := True;
                  else
                     if Layer = 1 then
                        raise Outline_Error with Path & ":" & Dec (I) & ": s- at layer 1: there is no layer above the sections of a chapter";
                     end if;
                     Layer := Layer - 1;
                  end if;
               end;
            elsif EG.Hyper_content /= null then
               declare
                  C : Outline_Grammar.Hyper_content_Type renames EG.Hyper_content.all;
                  Written : constant String := To_String (C.Hyper_uuid);
                  After : constant String := Canonical_Id (Written);
               begin
                  Add_Content (Prefix_Char (C.Hyper_prefix), Written, Depth_Of (C.Hyper_content_1), Title_Of (C), I);
                  if Inserts.Contains (After) then
                     --  what the text declares does not move the layer a bare s: row of the outline takes
                     declare
                        Kept_Layer : constant Depth_Range := Layer;
                     begin
                     for D of Inserts.Element (After) loop
                        Add_Content ((if D.Figure then 'f' else 's'), To_String (D.Written), (if D.Figure then 0 else D.Depth),
                                     Null_Unbounded_String, I, Named => True, In_Toc => D.In_Toc,
                                     Where => To_String (D.Where), Count => To_String (D.Count));
                     end loop;
                     Layer := Kept_Layer;
                     end;
                  end if;
               end;
            end if;
         end;
       end loop;
      end loop;

      --  an id that also has a row without "#" is not left out: the line that names it is a comment about it
      for E of R.Rows loop
         if R.Excluded.Contains (To_String (E.Uuid)) then
            R.Excluded.Delete (To_String (E.Uuid));
         end if;
      end loop;

      if R.Has_Volumes then
         for E of R.Rows loop
            if Length (E.Volume) = 0 then
               raise Outline_Error with
                 Path & ": " & To_String (E.Token) & " comes before the first volume (v:) row; in an outline with volumes every entry belongs to one";
            end if;
         end loop;
      end if;

      return R;
   end Load;

   -- ── Display ──────────────────────────────────────────────────────────────

   function Number_Text (E : Row) return String is
     (Format_Number (E.Style, E.N) & To_String (E.Suffix));

   function Display
     (E : Row; Number_Only : Boolean := False;
      Short_Form : Boolean := False;
      Path_Only  : Boolean := False;
      Own        : Boolean := False) return String is

      --  the sign, then the path: "§3.2", "Section 3.2", "3.2" (a sign that ends in a letter or a dot gets a blank)
      function With_Prefix (Pre, Pth : String) return String is
      begin
         if Pre = "" then
            return Pth;
         elsif Pre (Pre'Last) in 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '.' then
            return Pre & " " & Pth;
         else
            return Pre & Pth;
         end if;
      end With_Prefix;
   begin
      case E.K is
         when Division | Front_Matter | Unlisted =>
            return To_String (E.Title);
         when Section =>
            if Own and then E.Own_Heading and then not Number_Only and then not Path_Only and then Length (E.Label) = 0
            then
               --  where it stands: "(a)"; the top layer keeps the sign, "§552"
               return (if E.Depth = 1 then With_Prefix (To_String (E.Sec_Prefix), To_String (E.Own))
                       else To_String (E.Own));
            end if;
            if Length (E.Label) > 0 then
               --  a labelled depth shows its label and its own number only ("Article II")
               declare
                  Num : constant String := Number_Text (E);
               begin
                  if Number_Only then
                     return Num;
                  elsif Short_Form and then Length (E.Short) > 0 then
                     return To_String (E.Short) & " " & Num;
                  else
                     return To_String (E.Label) & " " & Num;
                  end if;
               end;
            elsif Number_Only then
               return Number_Text (E);
            elsif Path_Only then
               return (if Length (E.Path) > 0 then To_String (E.Path) else Number_Text (E));
            elsif Length (E.Path) > 0 then
               return With_Prefix (To_String (E.Sec_Prefix), To_String (E.Path));      --  "§3", "§3.2", "§3.2.1"
            else
               return With_Prefix (To_String (E.Sec_Prefix), Dec (E.N));
            end if;
         when Figure =>
            if Number_Only or else Path_Only or else Length (E.Label) = 0 then
               return To_String (E.Path);
            elsif Short_Form and then Length (E.Short) > 0 then
               return To_String (E.Short) & " " & To_String (E.Path);
            else
               return To_String (E.Label) & " " & To_String (E.Path);
            end if;
         when Chapter | Part | Volume =>
            if E.Style = No_Number then
               if Length (E.Label) > 0 then
                  return To_String (E.Label);
               else
                  return To_String (E.Title);
               end if;
            end if;
            declare
               Num : constant String := Number_Text (E);
            begin
               if Number_Only or else Length (E.Label) = 0 then
                  return Num;
               end if;
               if Short_Form then
                  if Length (E.Short) > 0 then
                     return To_String (E.Short) & " " & Num;
                  else
                     return Num;
                  end if;
               end if;
               return To_String (E.Label) & " " & Num;
            end;
      end case;
   end Display;

   function Heading
     (E : Row; Separator : String := ": "; With_Title : Boolean := True) return String is
      Disp  : constant String :=
        (if E.K in Division | Front_Matter | Unlisted then "" else Display (E, Own => True));
      Title : constant String := (if With_Title then To_String (E.Title) else "");
   begin
      if Disp /= "" and then Title /= "" and then Disp /= Title then
         return Disp & Separator & Title;
      elsif Disp /= "" then
         return Disp;
      else
         return Title;
      end if;
   end Heading;

end Outline;
