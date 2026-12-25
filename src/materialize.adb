--  materialize.adb — the per-file pass, byte-identical to render.py.

with Ada.Exceptions;
with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Directories;
with Ada.Strings.Fixed;
with GNAT.SHA1;

with Chapter_Pieces;
with Chapter_Pieces.Parser;
with Chapter_Regions;
with Chapter_Regions.Parser;
with Chapter_Typst;
with Chapter_Typst.Parser;
with Files;
with Outline;

package body Materialize is

   use type Outline.Kind;
   use type Chapter_Pieces.Hyper_token_Access;
   use type Chapter_Pieces.Hyper_escape_Access;
   use type Chapter_Regions.Hyper_fence_Access;
   use type Chapter_Regions.Hyper_token_Access;
   use type Chapter_Regions.Hyper_escape_Access;
   use type Chapter_Typst.Hyper_token_Access;
   use type Chapter_Typst.Hyper_escape_Access;

   package Line_Vectors is new Ada.Containers.Vectors
     (Positive, Unbounded_String);

   type Section_Mark is record
      Line : Natural;           -- 0-based line index in the source
      Uuid : Unbounded_String;
   end record;
   package Mark_Vectors is new Ada.Containers.Vectors (Positive, Section_Mark);

   function Is_Space (C : Character) return Boolean is
   begin
      return C = ' ' or else C = Character'Val (9) or else C = Character'Val (13);
   end Is_Space;

   function Strip_WS (S : String) return String is
      First : Natural := S'First;
      Last  : Natural := S'Last;
   begin
      while First <= Last and then Is_Space (S (First)) loop
         First := First + 1;
      end loop;
      while Last >= First and then Is_Space (S (Last)) loop
         Last := Last - 1;
      end loop;
      if First > Last then
         return "";
      end if;
      return S (First .. Last);
   end Strip_WS;

   function Split_Lines (Text : String) return Line_Vectors.Vector is
      Lines : Line_Vectors.Vector;
      Start : Natural := Text'First;
   begin
      for I in Text'Range loop
         if Text (I) = ASCII.LF then
            Lines.Append (To_Unbounded_String (Text (Start .. I - 1)));
            Start := I + 1;
         end if;
      end loop;
      Lines.Append (To_Unbounded_String (Text (Start .. Text'Last)));
      return Lines;
   end Split_Lines;

   function Join_Lines (Lines : Line_Vectors.Vector) return Unbounded_String is
      Acc : Unbounded_String;
   begin
      for I in 1 .. Natural (Lines.Length) loop
         if I > 1 then
            Append (Acc, ASCII.LF);
         end if;
         Append (Acc, Lines (I));
      end loop;
      return Acc;
   end Join_Lines;

   -- ── scanning: the pieces of a text ──────────────────────────────────────

   --  The grammar (grammars/chapter_tokens.hbnf) cuts a text into pieces that stand one after another; a piece is
   --  kept here as what it is and where it stands.
   type Piece_Kind is (P_Text, P_Token, P_Escape, P_Fence, P_Comment, P_Span);
   type Piece is record
      Kind  : Piece_Kind;
      First : Natural;
      Last  : Natural;
   end record;
   package Piece_Vectors is new Ada.Containers.Vectors (Positive, Piece);

   --  the next piece of Length characters after the last
   procedure Add (Pieces : in out Piece_Vectors.Vector; Kind : Piece_Kind; Start : Natural; Length : Natural) is
      First : constant Natural := (if Pieces.Is_Empty then Start else Pieces.Last_Element.Last + 1);
   begin
      Pieces.Append (Piece'(Kind, First, First + Length - 1));
   end Add;

   procedure Bad_Text (Message : String) is
   begin
      --  the only text the grammar does not take is one that is not UTF-8
      raise Text_Error with "not valid UTF-8 text (line:column " & Message (Message'First .. Ada.Strings.Fixed.Index (Message, ": ") - 1) & ")";
   end Bad_Text;

   --  tokens, escapes and text: code is read like any text
   function Token_Pieces (Text : String) return Piece_Vectors.Vector is
      Pieces : Piece_Vectors.Vector;
      Tree   : Chapter_Pieces.Hyper_pieces_Type;
   begin
      Tree := Chapter_Pieces.Parser.Parse_Text (Text);
      for P of Tree loop
         if P.Hyper_token /= null then
            Add (Pieces, P_Token, Text'First, 1 + Length (P.Hyper_token.Hyper_tbody));
         elsif P.Hyper_escape /= null then
            Add (Pieces, P_Escape, Text'First, Length (P.Hyper_escape.Hyper_escaped) + Length (P.Hyper_escape.Hyper_halved));
         else
            Add (Pieces, P_Text, Text'First, Length (P.Hyper_text));
         end if;
      end loop;
      Chapter_Pieces.Parser.Free_Hyper_pieces (Tree);
      return Pieces;
   exception
      when E : Chapter_Pieces.Parser.Parse_Error =>
         Bad_Text (Ada.Exceptions.Exception_Message (E));
         return Pieces;
   end Token_Pieces;

   function Fence_Length (F : Chapter_Regions.Hyper_fence_Type) return Natural is
   begin
      return Length (F.Hyper_bfence_x96x96x96x96x96) + Length (F.Hyper_bfence_x96x96x96x96)
        + Length (F.Hyper_bfence_x96x96x96) + Length (F.Hyper_tfence_x126x126x126x126x126)
        + Length (F.Hyper_tfence_x126x126x126x126) + Length (F.Hyper_tfence_x126x126x126);
   end Fence_Length;

   --  the same with fenced code, HTML comments and code spans as pieces of their own
   function Region_Pieces (Text : String) return Piece_Vectors.Vector is
      Pieces : Piece_Vectors.Vector;
      Tree   : Chapter_Regions.Hyper_regions_Type;
   begin
      Tree := Chapter_Regions.Parser.Parse_Text (Text);
      for P of Tree loop
         if P.Hyper_fence /= null then
            Add (Pieces, P_Fence, Text'First, Fence_Length (P.Hyper_fence.all));
         elsif P.Hyper_token /= null then
            Add (Pieces, P_Token, Text'First, 1 + Length (P.Hyper_token.Hyper_tbody));
         elsif P.Hyper_escape /= null then
            Add (Pieces, P_Escape, Text'First, Length (P.Hyper_escape.Hyper_escaped) + Length (P.Hyper_escape.Hyper_halved));
         elsif Length (P.Hyper_comment) > 0 then
            Add (Pieces, P_Comment, Text'First, Length (P.Hyper_comment));
         elsif Length (P.Hyper_span) > 0 then
            Add (Pieces, P_Span, Text'First, Length (P.Hyper_span));
         else
            Add (Pieces, P_Text, Text'First, Length (P.Hyper_rtext));
         end if;
      end loop;
      Chapter_Regions.Parser.Free_Hyper_regions (Tree);
      return Pieces;
   exception
      when E : Chapter_Regions.Parser.Parse_Error =>
         Bad_Text (Ada.Exceptions.Exception_Message (E));
         return Pieces;
   end Region_Pieces;

   --  the inside of a <!--raw-typst ...--> comment: Typst raw text and math are text
   function Typst_Pieces (Text : String) return Piece_Vectors.Vector is
      Pieces : Piece_Vectors.Vector;
      Tree   : Chapter_Typst.Hyper_typst_Type;
   begin
      Tree := Chapter_Typst.Parser.Parse_Text (Text);
      for P of Tree loop
         if P.Hyper_token /= null then
            Add (Pieces, P_Token, Text'First, 1 + Length (P.Hyper_token.Hyper_tbody));
         elsif P.Hyper_escape /= null then
            Add (Pieces, P_Escape, Text'First, Length (P.Hyper_escape.Hyper_escaped) + Length (P.Hyper_escape.Hyper_halved));
         else
            Add (Pieces, P_Text, Text'First, Length (P.Hyper_traw) + Length (P.Hyper_tmath) + Length (P.Hyper_ttext));
         end if;
      end loop;
      Chapter_Typst.Parser.Free_Hyper_typst (Tree);
      return Pieces;
   exception
      when E : Chapter_Typst.Parser.Parse_Error =>
         Bad_Text (Ada.Exceptions.Exception_Message (E));
         return Pieces;
   end Typst_Pieces;

   Raw_Open : constant String := "<!--raw-typst";

   function Is_Raw_Typst (Text : String; P : Piece) return Boolean is
   begin
      return P.Kind = P_Comment and then P.Last - P.First + 1 >= Raw_Open'Length
        and then Text (P.First .. P.First + Raw_Open'Length - 1) = Raw_Open;
   end Is_Raw_Typst;

   --  The pieces that the tokens of a text are read from.  With literal code the fences and spans hold none;
   --  comments are read for tokens all the same, the raw Typst ones as Typst.  A file is scanned several times in
   --  a run (the anchors, the pre-scan of a set, the check or the rendering), so what was read is kept, a few
   --  thousand bytes a chapter, under the SHA-1 of the text; the store is emptied if it grows past Kept_Most.
   package Piece_Maps is new Ada.Containers.Indefinite_Ordered_Maps
     (String, Piece_Vectors.Vector, "<", Piece_Vectors."=");
   Kept      : Piece_Maps.Map;
   Kept_Most : constant := 200_000;

   function Pieces_Of (Text : String; Literal_Code : Boolean) return Piece_Vectors.Vector is
      Result : Piece_Vectors.Vector;
   begin
      if Ada.Strings.Fixed.Index (Text, "[[") = 0 then
         if Text'Length > 0 then
            Result.Append (Piece'(P_Text, Text'First, Text'Last));
         end if;
         return Result;
      end if;
      declare
         Key : constant String := (if Literal_Code then "L" else "-") & GNAT.SHA1.Digest (Text);
         At_Key : constant Piece_Maps.Cursor := Kept.Find (Key);
      begin
         if Piece_Maps.Has_Element (At_Key) then
            --  the same text may stand at other indexes of another string
            declare
               Found : Piece_Vectors.Vector := Piece_Maps.Element (At_Key);
               Shift : constant Integer := Text'First - Found.First_Element.First;
            begin
               for P of Found loop
                  P.First := P.First + Shift;
                  P.Last := P.Last + Shift;
               end loop;
               return Found;
            end;
         end if;
      if not Literal_Code then
         Result := Token_Pieces (Text);
      else
         for P of Region_Pieces (Text) loop
            if Is_Raw_Typst (Text, P) then
               for Q of Typst_Pieces (Text (P.First .. P.Last)) loop
                  Result.Append (Q);
               end loop;
            elsif P.Kind = P_Comment then
               --  a comment is not code: its tokens count
               for Q of Token_Pieces (Text (P.First .. P.Last)) loop
                  Result.Append (Q);
               end loop;
            else
               Result.Append (P);
            end if;
         end loop;
      end if;
         if Natural (Kept.Length) >= Kept_Most then
            Kept.Clear;
         end if;
         Kept.Insert (Key, Result);
      end;
      return Result;
   end Pieces_Of;

   --  where the fenced code and the comments of a text stand, in order (empty without reading it when it has none)
   function Blocks_Of (Text : String; Comments : Boolean) return Piece_Vectors.Vector is
      Result : Piece_Vectors.Vector;
   begin
      if Ada.Strings.Fixed.Index (Text, "```") = 0 and then Ada.Strings.Fixed.Index (Text, "~~~") = 0
        and then (not Comments or else Ada.Strings.Fixed.Index (Text, "<!--") = 0)
      then
         return Result;
      end if;
      for P of Region_Pieces (Text) loop
         if P.Kind = P_Fence or else (Comments and then P.Kind = P_Comment) then
            Result.Append (P);
         end if;
      end loop;
      return Result;
   end Blocks_Of;

   --  is position K inside one of the blocks?  (Next is where to go on looking: positions are asked in order)
   function Inside (Blocks : Piece_Vectors.Vector; Next : in out Positive; K : Natural) return Boolean is
   begin
      while Next <= Natural (Blocks.Length) and then Blocks (Next).Last < K loop
         Next := Next + 1;
      end loop;
      return Next <= Natural (Blocks.Length) and then Blocks (Next).First <= K;
   end Inside;

   function Headings (Text : String; Comments : Boolean := True) return Heading_Vectors.Vector is
      Result : Heading_Vectors.Vector;
      Blocks : constant Piece_Vectors.Vector := Blocks_Of (Text, Comments);
      Line   : Positive := 1;
      Next   : Positive := 1;
      P      : Natural := Text'First;
   begin
      while P <= Text'Last loop
         declare
            E : Natural := P;
            H : Natural := P;
         begin
            while E <= Text'Last and then Text (E) /= ASCII.LF loop
               E := E + 1;
            end loop;
            while H < E and then Text (H) = '#' loop
               H := H + 1;
            end loop;
            if H - P in 1 .. 6 and then H < E and then (Text (H) = ' ' or else Text (H) = ASCII.HT)
              and then not Inside (Blocks, Next, P)
            then
               declare
                  Body_Text : constant String := Strip_WS (Text (H .. E - 1));
                  Last      : Natural := Body_Text'Last;
               begin
                  while Last >= Body_Text'First and then Body_Text (Last) = '#' loop
                     Last := Last - 1;
                  end loop;
                  --  a closing run of # counts only after a blank
                  if Last < Body_Text'Last and then Last >= Body_Text'First and then Body_Text (Last) not in ' ' | ASCII.HT then
                     Last := Body_Text'Last;
                  end if;
                  Result.Append
                    (Heading_Line'(Level => H - P,
                                   Line  => Line,
                                   Text  => To_Unbounded_String (Strip_WS (Body_Text (Body_Text'First .. Last)))));
               end;
            end if;
            P := E + 1;
            Line := Line + 1;
         end;
      end loop;
      return Result;
   end Headings;

   -- ── names declared in the text ──────────────────────────────────────────

   function Starts_With (S, Prefix : String) return Boolean is
     (S'Length >= Prefix'Length and then S (S'First .. S'First + Prefix'Length - 1) = Prefix);

   --  the fenced code, the comments and the code spans of a text
   function Code_Of (Text : String) return Piece_Vectors.Vector is
      Result : Piece_Vectors.Vector;
   begin
      for P of Region_Pieces (Text) loop
         if P.Kind in P_Fence | P_Comment | P_Span then
            Result.Append (P);
         end if;
      end loop;
      return Result;
   end Code_Of;

   function Covers (Regions : Piece_Vectors.Vector; K : Natural) return Boolean is
     (for some P of Regions => K in P.First .. P.Last);

   --  what stands where the token Text (First .. Last) is: the line it is on
   type Spot is record
      Line       : Positive;
      Line_Start : Positive;
      Level      : Natural;       -- the heading level of the line, 0 when it is none
   end record;

   --  Spots are asked for in the order of the text, so the lines are counted once: From carries the place on
   type Line_Count is record
      At_Char : Positive := 1;      --  the characters before this one are counted (an offset from Text'First, plus 1)
      Line    : Positive := 1;
      Start   : Natural := 0;       --  the offset of the current line's first character
   end record;

   function Spot_Of (Text : String; First : Positive; From : in out Line_Count) return Spot is
      N : Natural := 0;
   begin
      for K in Text'First + From.At_Char - 1 .. First - 1 loop
         if Text (K) = ASCII.LF then
            From.Line := From.Line + 1;
            From.Start := K + 1 - Text'First;
         end if;
      end loop;
      From.At_Char := First - Text'First + 1;
      declare
         Start : constant Positive := Text'First + From.Start;
      begin
         while Start + N <= Text'Last and then Text (Start + N) = '#' loop
            N := N + 1;
         end loop;
         if N not in 1 .. 6 or else Start + N > Text'Last or else Text (Start + N) not in ' ' | ASCII.HT then
            N := 0;
         end if;
         return (From.Line, Start, N);
      end;
   end Spot_Of;

   --  a token's body with the word form of its prefix written as the letter: "sec3:id1" is "s3:id1"
   function Canonical_Body (B : String) return String is
      F : Natural := B'First;
   begin
      while F <= B'Last and then B (F) in ' ' | ASCII.HT | ASCII.LF | ASCII.CR loop
         F := F + 1;
      end loop;
      declare
         E : Natural := F;
         K : Natural;
      begin
         while E <= B'Last and then B (E) in 'a' .. 'z' loop
            E := E + 1;
         end loop;
         K := E;
         while K <= B'Last and then B (K) in '0' .. '9' loop
            K := K + 1;
         end loop;
         if K > B'Last or else B (K) /= ':' or else E = F then
            return B;
         end if;
         return B (B'First .. F - 1) & Outline.Short_Prefix (B (F .. E - 1)) & B (E .. B'Last);
      end;
   end Canonical_Body;

   --  the depth written on a section token says how deep it is where it is declared; a reference is to the section,
   --  whatever its depth: "s2:id1" reads as "s:id1"
   function No_Depth (B : String) return String is
      K : constant Natural := Ada.Strings.Fixed.Index_Non_Blank (B);
   begin
      if K > 0 and then K + 2 <= B'Last and then B (K) = 's' and then B (K + 1) in '1' .. '9' and then B (K + 2) = ':' then
         return B (B'First .. K) & B (K + 2 .. B'Last);
      end if;
      return B;
   end No_Depth;

   function Declares (It : Item) return Boolean is
     (It.Plain and then ((It.Head = 's' and then It.Place in Heading_Lead | Bold_Lead
                          and then (It.Place = Bold_Lead or else It.Level >= 2))
                         or else (It.Head = 'f' and then It.Place = Image_Lead)));

   function Items_Of (Text : String; Literal_Code : Boolean) return Item_Vectors.Vector is
      Result : Item_Vectors.Vector;
      Lines  : Line_Count;
      --  code is looked for only when some token stands in a place
      Code   : Piece_Vectors.Vector;
      Have_Code : Boolean := False;
   begin
      for P of Pieces_Of (Text, Literal_Code) loop
         if P.Kind = P_Token then
            declare
               B     : constant String := Strip_WS (Canonical_Body (Text (P.First + 2 .. P.Last - 2)));
               Colon : constant Natural := Ada.Strings.Fixed.Index (B, ":");
               Pipe  : constant Natural := Ada.Strings.Fixed.Index (B, "|");
            begin
               if Colon > B'First and then (Pipe = 0 or else Colon < Pipe)
                 and then B (B'First) in 's' | 'c' | 'p' | 'a' | 'd' | 'n' | 'u' | 'v' | 'f'
                 and then (for all K in B'First + 1 .. Colon - 1 => B (K) in '1' .. '9')
                 and then Colon <= B'First + 2
               then
                  declare
                     S      : constant Spot := Spot_Of (Text, P.First, Lines);
                     Before : constant String := Text (S.Line_Start .. P.First - 1);
                     Lead   : constant Boolean := (for all C of Before => C in ' ' | '*' | '_' | '>' | ASCII.HT);
                     Written : constant String := Strip_WS (B (Colon + 1 .. (if Pipe = 0 then B'Last else Pipe - 1)));
                     Place  : Place_Kind;
                     Found  : Boolean := True;
                  begin
                     if S.Level > 0 then
                        Place := (if (for all K in Before'First + S.Level .. Before'Last => Before (K) in ' ' | ASCII.HT)
                                  then Heading_Lead else Heading_Later);
                     elsif Before = "**" and then P.Last + 2 <= Text'Last and then Text (P.Last + 1 .. P.Last + 2) = "**" then
                        Place := Bold_Lead;
                     elsif Strip_WS (Before) = "![" then
                        Place := Image_Lead;
                     elsif B (B'First) = 'f' and then Lead then
                        Place := Line_Lead;
                     else
                        Found := False;
                     end if;
                     if Found then
                        if not Have_Code then
                           Code := Code_Of (Text);
                           Have_Code := True;
                        end if;
                        if not Covers (Code, P.First) then
                           declare
                              Count : Unbounded_String;
                              Plain : Boolean := True;
                              From  : Natural := Pipe;
                           begin
                              --  the flags, one by one: |hide and |count:4A leave the token a declaration
                              while From /= 0 loop
                                 declare
                                    Next : constant Natural := Ada.Strings.Fixed.Index (B (From + 1 .. B'Last), "|");
                                    Flag : constant String := Strip_WS (B (From + 1 .. (if Next = 0 then B'Last else Next - 1)));
                                 begin
                                    if Starts_With (Flag, "count:") then
                                       Count := To_Unbounded_String (Strip_WS (Flag (Flag'First + 6 .. Flag'Last)));
                                    elsif Flag /= "hide" then
                                       Plain := False;
                                    end if;
                                    From := Next;
                                 end;
                              end loop;
                           Result.Append
                             (Item'(Head    => B (B'First),
                                    Digit   => (if Colon = B'First + 2
                                                then Character'Pos (B (B'First + 1)) - Character'Pos ('0') else 0),
                                    Written => To_Unbounded_String (Written),
                                    Id      => To_Unbounded_String (Outline.Canonical_Id (Written)),
                                    Place   => Place,
                                    Plain   => Plain,
                                    Count   => Count,
                                    Level   => S.Level,
                                    Line    => S.Line));
                           end;
                        end if;
                     end if;
                  end;
               end if;
            end;
         end if;
      end loop;
      return Result;
   end Items_Of;

   function Without_Excluded (Text : String; O : Outline.Outline_Type; Literal_Code : Boolean) return String is
   begin
      if O.Excluded.Is_Empty or else Ada.Strings.Fixed.Index (Text, "[[") = 0 then
         return Text;
      end if;
      declare
         Items : constant Item_Vectors.Vector := Items_Of (Text, Literal_Code);
      begin
         if not (for some It of Items => O.Excluded.Contains (To_String (It.Id))) then
            return Text;
         end if;
         declare
            Lines  : Line_Vectors.Vector := Split_Lines (Text);
            Count  : constant Natural := Natural (Lines.Length);
            --  the level of the heading of each line (0: none), and whether an entry with a row stands there
            Level  : array (1 .. Count + 1) of Natural := [others => 0];
            Listed : array (1 .. Count + 1) of Boolean := [others => False];
            Blank  : array (1 .. Count + 1) of Boolean := [others => False];
         begin
            for H of Headings (Text, Comments => True) loop
               Level (H.Line) := H.Level;
            end loop;
            for It of Items loop
               if O.By_Uuid.Contains (To_String (It.Id)) then
                  Listed (It.Line) := True;
               end if;
            end loop;
            for It of Items loop
               if O.Excluded.Contains (To_String (It.Id)) then
                  if It.Level = 1 and then It.Head /= 's' then
                     Blank := [others => True];
                  elsif It.Level > 1 then
                     Blank (It.Line) := True;
                     for L in It.Line + 1 .. Count loop
                        exit when Listed (L) or else (Level (L) > 0 and then Level (L) <= It.Level);
                        Blank (L) := True;
                     end loop;
                  elsif It.Place = Bold_Lead then
                     Blank (It.Line) := True;
                     for L in It.Line + 1 .. Count loop
                        exit when Listed (L) or else Level (L) > 0
                          or else (for all C of To_String (Lines (L)) => C in ' ' | ASCII.HT | ASCII.CR);
                        Blank (L) := True;
                     end loop;
                  elsif It.Place in Image_Lead | Line_Lead then
                     Blank (It.Line) := True;
                  end if;
               end if;
            end loop;
            for L in 1 .. Count loop
               if Blank (L) then
                  Lines.Replace_Element (L, Null_Unbounded_String);
               end if;
            end loop;
            return To_String (Join_Lines (Lines));
         end;
      end;
   end Without_Excluded;

   function Scan (Text : String; Literal_Code : Boolean; Want_Text : Boolean := True) return Segment_Vectors.Vector is
      Pieces : constant Piece_Vectors.Vector := Pieces_Of (Text, Literal_Code);
      Result : Segment_Vectors.Vector;
      Lit    : Unbounded_String;       -- the literal text collected since the last token
      Line   : Natural := 1;
      Line_Start : Natural := Text'First;
      --  the fenced code of the text, looked for only when a token stands on a heading line
      Fences : Piece_Vectors.Vector;
      Have_Fences : Boolean := False;
      Next_Fence : Positive := 1;
      Code_At : Piece_Vectors.Vector;   -- code and comments, looked for only when there is a [[ref:...]]
      Have_Code : Boolean := False;

      procedure Flush is
      begin
         if Length (Lit) > 0 then
            Result.Append (Segment'(Is_Token => False, Text => Lit, Line => 0, Col => 0, Heading => False, Lead => False, End_Line => 0, Code => False, Own => False));
            Lit := Null_Unbounded_String;
         end if;
      end Flush;

      --  count the lines of Text (First .. Last)
      procedure Lines_Of (First, Last : Natural) is
      begin
         for K in First .. Last loop
            if Text (K) = ASCII.LF then
               Line := Line + 1;
               Line_Start := K + 1;
            end if;
         end loop;
      end Lines_Of;

      --  is the line that starts at Line_Start a heading (## to ######)?  Looks at its first characters only.
      function Heading_Line return Boolean is
         N : Natural := 0;
         I : Natural := Line_Start;
      begin
         while I <= Text'Last and then Text (I) = '#' loop
            N := N + 1;
            I := I + 1;
         end loop;
         return N in 2 .. 6 and then I <= Text'Last and then (Text (I) = ' ' or else Text (I) = ASCII.HT);
      end Heading_Line;

      function Fenced (K : Natural) return Boolean is
      begin
         if not Have_Fences then
            Fences := Blocks_Of (Text, Comments => False);
            Have_Fences := True;
         end if;
         return Inside (Fences, Next_Fence, K);
      end Fenced;
   begin
      for P of Pieces loop
         case P.Kind is
            when P_Escape =>
               --  half the backslashes; an escape that ends in [[ is an odd run, and the [[ is text
               declare
                  Odd : constant Boolean := Text (P.Last) = '[';
                  N   : constant Natural := P.Last - P.First + 1 - (if Odd then 2 else 0);
               begin
                  if Want_Text then
                     for X in 1 .. N / 2 loop
                        Append (Lit, "\");
                     end loop;
                     if Odd then
                        Append (Lit, "[[");
                     end if;
                  end if;
               end;
            when P_Token =>
               Flush;
               declare
                  Lead       : Boolean := True;
                  Start_Line : constant Natural := Line;
                  Col        : constant Natural := P.First - Line_Start + 1;
                  Head       : Boolean := Heading_Line;
                  Body_Text  : constant String := No_Depth (Canonical_Body (Text (P.First + 2 .. P.Last - 2)));
                  Code       : Boolean := False;
               begin
                  if Starts_With (Strip_WS (Body_Text), "r:") then
                     if not Have_Code then
                        Code_At := Code_Of (Text);
                        Have_Code := True;
                     end if;
                     Code := Covers (Code_At, P.First);
                  end if;
                  for K in Line_Start .. P.First - 1 loop
                     if Text (K) not in ' ' | '*' | '_' | '>' | ASCII.HT then
                        Lead := False;
                        exit;
                     end if;
                  end loop;
                  Lines_Of (P.First, P.Last);
                  Head := Head and then Line = Start_Line and then not Fenced (P.First);
                  Result.Append
                    (Segment'(Is_Token => True, Text => To_Unbounded_String (Body_Text),
                              Line => Start_Line, Col => Col, Heading => Head, Lead => Lead, End_Line => Line, Code => Code,
                              Own => (Head and then (for all C of Text (Line_Start .. P.First - 1) => C in '#' | ' ' | ASCII.HT))
                                     or else Strip_WS (Text (Line_Start .. P.First - 1)) = "**"));
               end;
            when others =>
               if Want_Text then
                  Append (Lit, Text (P.First .. P.Last));
               end if;
               Lines_Of (P.First, P.Last);
         end case;
      end loop;
      Flush;
      return Result;
   end Scan;

   --  The plain Markdown copy has no Typst in it: the <!--raw-typst ...--> comments the author wrote (page breaks,
   --  layout) are taken out, except inside fenced code and code spans, where they are text.
   function Strip_Raw_Typst (Text : String) return Unbounded_String is
      Result : Unbounded_String;
      Skip_Eol : Boolean := False;
   begin
      if Ada.Strings.Fixed.Index (Text, Raw_Open) = 0 then
         return To_Unbounded_String (Text);
      end if;
      for P of Region_Pieces (Text) loop
         if Is_Raw_Typst (Text, P) then
            --  a comment that was a line of its own leaves no blank line behind
            Skip_Eol := Length (Result) = 0 or else Element (Result, Length (Result)) = ASCII.LF;
         else
            declare
               First : constant Natural :=
                 (if Skip_Eol and then Text (P.First) = ASCII.LF then P.First + 1 else P.First);
            begin
               if P.Kind = P_Token then
                  --  a footnote may hold a comment too
                  Append (Result, "[[");
                  Append (Result, Strip_Raw_Typst (Text (First + 2 .. P.Last - 2)));
                  Append (Result, "]]");
               else
                  Append (Result, Text (First .. P.Last));
               end if;
               Skip_Eol := False;
            end;
         end if;
      end loop;
      return Result;
   end Strip_Raw_Typst;

   -- ── token substitution ───────────────────────────────────────────────────

   --  Replace every [[…]] token in Text with its resolved value, appending one
   --  "path:line: message" entry to Errors per unresolvable token (and one to Warnings per token
   --  that resolved with a warning).  The output is not yet the final file: section page markers are
   --  planted by the caller.
   function Substitute
     (R : Tokens.Resolver; Text : String; Src_Path : String; Literal_Code : Boolean;
      Errors : in out Error_List; Warnings : in out Error_List) return Unbounded_String is

      Acc  : Unbounded_String;
      Segs : constant Segment_Vectors.Vector := Scan (Text, Literal_Code);
      Gap  : Boolean := False;   -- the token just written wrote nothing, after a blank
      Paged : Unbounded_String;   -- the ids that carry their page in the paragraph being written (xref of the build block)

      --  one reference of a chapter or a section (the entries that carry a page marker) with nothing after the id: [[c:id00042]], [[s2:id00101]]
      function Plain_Ref (B : String) return Boolean is
         I : Natural := B'First;
      begin
         if B'Length < 8 or else not (B (I) in 'c' | 's') then
            return False;
         end if;
         I := I + 1;
         while I <= B'Last and then B (I) in '0' .. '9' loop
            I := I + 1;
         end loop;
         if I + 2 > B'Last or else B (I) /= ':' or else B (I + 1 .. I + 2) /= "id" then
            return False;
         end if;
         for K in Outline.Canonical_Id (B (I + 1 .. B'Last))'Range loop
            if K > I + 2 and then B (K) not in '0' .. '9' then
               return False;
            end if;
         end loop;
         return True;
      end Plain_Ref;

      function Id_Of (B : String) return String is
      begin
         return "," & Outline.Canonical_Id (B (B'First + Ada.Strings.Fixed.Index (B, ":") .. B'Last)) & ",";
      end Id_Of;

      --  inside an HTML comment still open on the line being written (raw Typst: <!--raw-typst ... -->), where a page
      --  marker, with its quotes, would break the Typst string the author wrote there
      function In_Comment return Boolean is
         S : constant String := To_String (Acc);
         Start : Natural := S'First;
         Open_At : Natural := 0;
      begin
         for K in reverse S'Range loop
            if S (K) = Character'Val (10) then
               Start := K + 1;
               exit;
            end if;
         end loop;
         for K in Start .. S'Last - 3 loop
            if S (K .. K + 3) = "<!--" then
               Open_At := K;
            end if;
         end loop;
         if Open_At = 0 then
            return False;
         end if;
         for K in Open_At .. S'Last - 2 loop
            if S (K .. K + 2) = "-->" then
               return False;
            end if;
         end loop;
         return True;
      end In_Comment;

      --  the line being written begins with # : a heading of any level
      function In_Heading_Line return Boolean is
         S : constant String := To_String (Acc);
         K : Natural := S'Last;
      begin
         while K >= S'First and then S (K) /= Character'Val (10) loop
            K := K - 1;
         end loop;
         return K < S'Last and then S (K + 1) = '#';
      end In_Heading_Line;

      --  more "(" than ")" on the line being written: the page goes in as ", see page N", not as a second parenthesis
      function In_Parens return Boolean is
         S : constant String := To_String (Acc);
         Depth : Integer := 0;
      begin
         for K in reverse S'Range loop
            exit when S (K) = Character'Val (10);
            if S (K) = ')' then
               Depth := Depth - 1;
            elsif S (K) = '(' then
               Depth := Depth + 1;
            end if;
         end loop;
         return Depth > 0;
      end In_Parens;
      --  an [ still open on the line being written: a link put here would stand inside another link or an image's text
      function In_Brackets return Boolean is
         S : constant String := To_String (Acc);
         Depth : Integer := 0;
      begin
         for K in reverse S'Range loop
            exit when S (K) = Character'Val (10);
            if S (K) = ']' then
               Depth := Depth - 1;
            elsif S (K) = '[' then
               Depth := Depth + 1;
            end if;
         end loop;
         return Depth > 0;
      end In_Brackets;

   begin
      for Ix in Segs.First_Index .. Segs.Last_Index loop
         declare
            S : constant Segment := Segs (Ix);
         begin
         if not S.Is_Token then
            if Ada.Strings.Fixed.Index (To_String (S.Text), (1 => Character'Val (10), 2 => Character'Val (10))) > 0 then
               Paged := Null_Unbounded_String;
            end if;
            --  a token that wrote nothing between two blanks ("## [[...|hide]] Title") leaves one, not two
            if Gap and then Length (S.Text) > 0 and then Element (S.Text, 1) = ' ' then
               Append (Acc, Slice (S.Text, 2, Length (S.Text)));
            else
               Append (Acc, S.Text);
            end if;
            Gap := False;
         else
            declare
               Rendered : Unbounded_String;
               Where    : constant String := Src_Path & ":" & Ada.Strings.Fixed.Trim (Natural'Image (S.Line), Ada.Strings.Left) & ": ";
            begin
               begin
                  Tokens.Set_Position (Src_Path, S.Line, S.Col);
                  declare
                     Written   : constant String := Strip_WS (To_String (S.Text));
                     Is_Cite   : constant Boolean := Starts_With (Written, "r:");
                     Pipe      : constant Natural := Ada.Strings.Fixed.Index (Written, "|");
                     Head_End  : constant Natural := (if Pipe = 0 then Written'Last else Pipe - 1);
                     Colon     : constant Natural := Ada.Strings.Fixed.Index (Written (Written'First .. Head_End), ":");
                     Key       : constant String :=
                       (if Colon = 0 then ""
                        else Outline.Canonical_Id (Strip_WS (Written (Colon + 1 .. Head_End))));

                     --  [[ref:id]] is the token of whatever the id is of: [[c:id]], [[s:id]], [[f:id]] ...
                     function Meant return String is
                     begin
                        if not R.O.By_Uuid.Contains (Key) then
                           raise Tokens.Tokens_Error with "UUID not in outline: ref:" & Key;
                        end if;
                        declare
                           T : constant String := To_String (R.O.Rows (R.O.By_Uuid.Element (Key)).Token);
                        begin
                           return T (T'First .. Ada.Strings.Fixed.Index (T, ":")) & Written (Colon + 1 .. Written'Last);
                        end;
                     end Meant;

                     Body_Text : constant String :=
                       (if Is_Cite then Meant else To_String (S.Text));
                     Flagged   : Unbounded_String := To_Unbounded_String (Body_Text);
                  begin
                     --  xref in the build block: every reference in running prose carries its page, once to the
                     --  paragraph; not in headings, not the chapter of "Chapter 3 §2" (the section carries it), not
                     --  a possessive ("[[c:id]]'s").
                     if R.Xref_Auto and then not S.Heading and then not In_Heading_Line and then not In_Comment
                       and then Plain_Ref (Body_Text)
                       and then Ada.Strings.Fixed.Index (To_String (Paged), Id_Of (Body_Text)) = 0
                     then
                        declare
                           Nxt  : constant String :=
                             (if Ix < Segs.Last_Index and then not Segs (Ix + 1).Is_Token
                              then To_String (Segs (Ix + 1).Text) else "");
                           Poss : constant Boolean :=
                             Nxt'Length > 0 and then (Nxt (Nxt'First) = ''' or else
                               (Nxt'Length >= 3 and then Nxt (Nxt'First .. Nxt'First + 2)
                                  = Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#99#)));
                           Comp : constant Boolean :=
                             Body_Text (Body_Text'First) = 'c' and then Nxt = " " and then Ix + 1 < Segs.Last_Index
                             and then Segs (Ix + 2).Is_Token
                             and then To_String (Segs (Ix + 2).Text) (1) in 's' | 'r';
                        begin
                           if not Poss and then not Comp then
                              Flagged := To_Unbounded_String (Body_Text & (if In_Parens then "|pgi" else "|pg"));
                              Append (Paged, Id_Of (Body_Text));
                           end if;
                        end;
                     end if;
                     --  an explicit |cf inside parentheses is "cf. ..." without a second pair
                     if Body_Text'Length > 3 and then Body_Text (Body_Text'Last - 2 .. Body_Text'Last) = "|cf"
                       and then In_Parens
                     then
                        Flagged := To_Unbounded_String (Body_Text & "i");
                     end if;
                     --  where a section stands it may show its own part alone (sec:heading:own)
                     if S.Own and then Body_Text'Length > 2 and then Body_Text (Body_Text'First .. Body_Text'First + 1) = "s:"
                     then
                        Flagged := To_Unbounded_String (Body_Text & "|own");
                     end if;
                     Append (Rendered, Tokens.Resolve (R, To_String (Flagged)));
                     --  a citation by [[ref:...]] is a link, except where a link cannot stand
                     if Is_Cite and then not S.Heading and then not S.Code and then not In_Heading_Line
                       and then not In_Comment and then not In_Brackets
                     then
                        declare
                           Row : constant Outline.Row := R.O.Rows (R.O.By_Uuid.Element (Key));
                        begin
                           if not R.Targets.Contains (Key) then
                              Warnings.Append (To_Unbounded_String
                                (Where & "ref:" & Key & " has no heading in the text to link to"));
                           elsif R.Plain then
                              declare
                                 File : constant String := R.Targets.Element (Key);
                                 Dir  : constant String :=
                                   (if Length (R.Vol_Dir) = 0 then "" else To_String (R.Vol_Dir) & "/");
                                 Here : constant String := Dir & Ada.Directories.Simple_Name (Src_Path);
                              begin
                                 Rendered := "[" & Rendered & "]("
                                   & (if File = Here then ""
                                      elsif Dir = "" then File
                                      elsif Starts_With (File, Dir) then File (File'First + Dir'Length .. File'Last)
                                      else "../" & File)
                                   & "#" & Key & ")";
                              end;
                           elsif not R.O.Has_Volumes or else Row.Volume = R.Current_Vol then
                              Rendered := "[" & Rendered & "](#pg-" & Key & ")";
                           end if;
                        end;
                     end if;
                  end;
                  declare
                     W : constant String := Tokens.Take_Warning;
                  begin
                     if W /= "" then
                        Warnings.Append (To_Unbounded_String (Where & W));
                     end if;
                  end;
               exception
                  when E : Tokens.Tokens_Error =>
                     declare
                        Msg : constant String := Ada.Exceptions.Exception_Message (E);
                     begin
                        Errors.Append (To_Unbounded_String (Where & Msg));
                        Append (Rendered, "[[ERROR:" & Msg & "]]");
                     end;
               end;
               Append (Acc, Rendered);
               Gap := Length (Rendered) = 0 and then Length (Acc) > 0 and then Element (Acc, Length (Acc)) = ' ';
            end;
         end if;
         end;
      end loop;
      return Acc;
   end Substitute;

   -- ── the order of the sections ────────────────────────────────────────────

   --  The sections of a chapter's text should stand in the order of the outline.  When they do not, the
   --  text is rewritten with the sections in outline order (a section runs from its heading to the next
   --  section heading; what comes before the first one stays at the top), and a warning names the file,
   --  the line and the two orders.
   function Reorder_Sections
     (R : Tokens.Resolver; Text : String; Src_Path : String; Units : Str_Sets.Set;
      Literal_Code : Boolean;
      Errors : in out Error_List; Warnings : in out Error_List) return Unbounded_String is

      type Seg is record
         First : Natural;     --  1-based line of its heading
         Idx   : Positive;    --  index of the section row in the outline
      end record;
      package Seg_Vectors is new Ada.Containers.Vectors (Positive, Seg);

      Found : Seg_Vectors.Vector;
      Ordered : Boolean := True;
      First_Bad : Natural := 0;

      --  the section tokens of the heading lines (## [[s:id]] Title): the first of each line counts.  Only the
      --  heading lines that hold one are read by the grammar.
      procedure Find_Sections is
      begin
         for H of Headings (Text, Comments => False) loop
            if H.Level >= 2 and then Index (H.Text, "[[s:") > 0 then
               for S of Scan (To_String (H.Text), Literal_Code, Want_Text => False) loop
                  if S.Is_Token and then Length (S.Text) >= 2 and then Slice (S.Text, 1, 2) = "s:" then
                     declare
                        B    : constant String := To_String (S.Text);
                        Rest : constant String := B (B'First + 2 .. B'Last);
                        Pipe : constant Natural := Ada.Strings.Fixed.Index (Rest, "|");
                        Uuid : constant String := Outline.Canonical_Id
                          (Strip_WS (if Pipe = 0 then Rest else Rest (Rest'First .. Pipe - 1)));
                     begin
                        if R.O.By_Uuid.Contains (Uuid)
                          and then Units.Contains (To_String (R.O.Rows (R.O.By_Uuid.Element (Uuid)).Parent))
                          and then R.O.Rows (R.O.By_Uuid.Element (Uuid)).K = Outline.Section
                        then
                           Found.Append (Seg'(First => H.Line, Idx => R.O.By_Uuid.Element (Uuid)));
                        end if;
                     end;
                     exit;
                  end if;
               end loop;
            end if;
         end loop;
      end Find_Sections;
   begin
      if Units.Is_Empty then
         return To_Unbounded_String (Text);
      end if;
      Find_Sections;

      for K in 2 .. Natural (Found.Length) loop
         if Found (K).Idx < Found (K - 1).Idx then
            Ordered := False;
            if First_Bad = 0 then
               First_Bad := K;
            end if;
         end if;
      end loop;
      if Ordered then
         return To_Unbounded_String (Text);
      end if;

      --  not in order: the same section twice makes the move ambiguous, so say so and leave the text alone
      for K in 1 .. Natural (Found.Length) loop
         for L in K + 1 .. Natural (Found.Length) loop
            if Found (K).Idx = Found (L).Idx then
               Errors.Append (To_Unbounded_String
                 (Src_Path & ":" & Ada.Strings.Fixed.Trim (Natural'Image (Found (L).First), Ada.Strings.Left)
                  & ": section " & To_String (R.O.Rows (Found (K).Idx).Uuid) & " has two headings (lines "
                  & Ada.Strings.Fixed.Trim (Natural'Image (Found (K).First), Ada.Strings.Left) & " and "
                  & Ada.Strings.Fixed.Trim (Natural'Image (Found (L).First), Ada.Strings.Left)
                  & ") and the sections are out of outline order: the sections cannot be reordered, fix the text"));
               return To_Unbounded_String (Text);
            end if;
         end loop;
      end loop;

      declare
         Lines    : Line_Vectors.Vector := Split_Lines (Text);
         Had_Eol  : constant Boolean := Natural (Lines.Length) > 0 and then Length (Lines.Last_Element) = 0;
         Order    : Seg_Vectors.Vector := Found;
         Result   : Line_Vectors.Vector;
         Text_Names, Outline_Names : Unbounded_String;

         function Name (Idx : Positive) return String is
         begin
            return Outline.Display (R.O.Rows (Idx)) & " " & To_String (R.O.Rows (Idx).Uuid);
         end Name;
      begin
         if Had_Eol then
            Lines.Delete_Last;
         end if;
         --  a stable insertion sort of the sections by their place in the outline
         for K in 2 .. Natural (Order.Length) loop
            declare
               Key : constant Seg := Order (K);
               J   : Natural := K;
            begin
               while J > 1 and then Order (J - 1).Idx > Key.Idx loop
                  Order (J) := Order (J - 1);
                  J := J - 1;
               end loop;
               Order (J) := Key;
            end;
         end loop;

         for K in 1 .. Natural (Found.Length) loop
            if K > 1 then
               Append (Text_Names, ", ");
               Append (Outline_Names, ", ");
            end if;
            Append (Text_Names, Name (Found (K).Idx));
            Append (Outline_Names, Name (Order (K).Idx));
         end loop;

         --  the text before the first section, then the sections in outline order
         for L in 1 .. Found (1).First - 1 loop
            Result.Append (Lines (L));
         end loop;
         for K in 1 .. Natural (Order.Length) loop
            declare
               First : constant Natural := Order (K).First;
               Last  : Natural := Natural (Lines.Length);
            begin
               for X in 1 .. Natural (Found.Length) loop
                  if Found (X).First = First and then X < Natural (Found.Length) then
                     Last := Found (X + 1).First - 1;
                  end if;
               end loop;
               --  a section ends with a blank line, whatever stood after it in the text
               if K > 1 and then Natural (Result.Length) > 0 and then Length (Result.Last_Element) > 0 then
                  Result.Append (Null_Unbounded_String);
               end if;
               for L in First .. Last loop
                  Result.Append (Lines (L));
               end loop;
            end;
         end loop;
         --  the text ends as it did: as many blank lines at the end as the original had
         declare
            Trailing : Natural := 0;
         begin
            for L in reverse 1 .. Natural (Lines.Length) loop
               exit when Length (Lines (L)) > 0;
               Trailing := Trailing + 1;
            end loop;
            while Natural (Result.Length) > 0 and then Length (Result.Last_Element) = 0 loop
               Result.Delete_Last;
            end loop;
            for L in 1 .. Trailing loop
               Result.Append (Null_Unbounded_String);
            end loop;
         end;
         if Had_Eol then
            Result.Append (Null_Unbounded_String);
         end if;

         Warnings.Append (To_Unbounded_String
           (Src_Path & ":" & Ada.Strings.Fixed.Trim (Natural'Image (Found (First_Bad).First), Ada.Strings.Left)
            & ": the sections stand in a different order than in the outline; the text has: " & To_String (Text_Names)
            & "; the outline has: " & To_String (Outline_Names) & "; the output has them in outline order"));
         return Join_Lines (Result);
      end;
   end Reorder_Sections;

   -- ── materialize one file ─────────────────────────────────────────────────

   function Source_Text
     (R : Tokens.Resolver; Src_Path : String; Units : Str_Sets.Set; Opts : Options;
      Errors : in out Error_List; Warnings : in out Error_List) return Unbounded_String is
      Raw : constant Unbounded_String :=
        (if R.O.Excluded.Is_Empty then Files.Read_Text (Src_Path)
         else To_Unbounded_String (Without_Excluded (To_String (Files.Read_Text (Src_Path)), R.O, Opts.Literal_Code)));

      function Rendered return Unbounded_String is
      begin
      if Opts.Markdown_Only then
         declare
            Plain : constant Unbounded_String := Strip_Raw_Typst (Files.Chars (Raw) (1 .. Length (Raw)));
         begin
            return Reorder_Sections
              (R, Files.Chars (Plain) (1 .. Length (Plain)), Src_Path, Units, Opts.Literal_Code, Errors, Warnings);
         end;
      end if;
      return Reorder_Sections (R, Files.Chars (Raw) (1 .. Length (Raw)), Src_Path, Units, Opts.Literal_Code, Errors, Warnings);
      end Rendered;
   begin
      return Rendered;
   exception
      when E : Text_Error =>
         raise Text_Error with Src_Path & ": " & Ada.Exceptions.Exception_Message (E);
   end Source_Text;

   procedure Materialize_File
     (R        : Tokens.Resolver;
      Src_Path : String;
      Dst_Path : String;
      Units    : Str_Sets.Set;
      Opts     : Options;
      Errors   : in out Error_List;
      Warnings : in out Error_List) is

      procedure Run is
      Src   : constant Unbounded_String := Source_Text (R, Src_Path, Units, Opts, Errors, Warnings);
      Text  : String renames Files.Chars (Src) (1 .. Length (Src));

      Marks    : Mark_Vectors.Vector;     --  planted after a section heading (the line after the blank one)
      Fig_Marks : Mark_Vectors.Vector;    --  planted at the end of the line that starts with a figure's token
      Seen_Fig : Str_Sets.Set;
      --  only a book that declares entries, or cites by ref:, is looked at for them
      Placed : constant Item_Vectors.Vector :=
        (if (for some E of R.O.Rows => E.Named) or else not R.Cited.Is_Empty
         then Items_Of (Text, Opts.Literal_Code) else Item_Vectors.Empty_Vector);
   begin
      --  An entry the text declares in a bold paragraph or an image's text has its page marker at the end of that
      --  line.  Markdown has no labels: there an anchor closes the line of every declared entry, and of the heading
      --  (or the figure's line) of a listed entry of this file that [[ref:...]] cites.
      for It of Placed loop
         declare
            Key : constant String := To_String (It.Id);
         begin
            if R.O.By_Uuid.Contains (Key) and then not Seen_Fig.Contains (Key) then
               declare
                  E     : constant Outline.Row := R.O.Rows (R.O.By_Uuid.Element (Key));
                  Mine  : constant Boolean := Units.Contains (Key) or else Units.Contains (To_String (E.Parent));
                  Named : constant Boolean := E.Named and then Declares (It) and then Mine;
                  Wanted : constant Boolean :=
                    (if Opts.Markdown_Only
                     then Named or else (R.Cited.Contains (Key) and then Mine and then It.Place /= Heading_Later)
                     else (Named and then It.Place in Bold_Lead | Image_Lead)
                          --  a numbered paragraph with a row has no heading to carry its mark: it gets one when cited
                          or else (R.Cited.Contains (Key) and then Mine and then It.Place = Bold_Lead
                                   and then E.K = Outline.Section));
               begin
                  if Wanted then
                     Seen_Fig.Include (Key);
                     Fig_Marks.Append (Section_Mark'(Line => It.Line - 1, Uuid => It.Id));
                  end if;
               end;
            end if;
         end;
      end loop;
      if not Opts.Markdown_Only then
         for S of Scan (Text, Opts.Literal_Code, Want_Text => False) loop
            if S.Is_Token then
               declare
                  Tok_Body : constant String := Strip_WS (To_String (S.Text));
               begin
                  if S.Heading and then Tok_Body'Length >= 2
                    and then Tok_Body (Tok_Body'First .. Tok_Body'First + 1) = "s:"
                  then
                     declare
                        Rest : constant String := Tok_Body (Tok_Body'First + 2 .. Tok_Body'Last);
                        Pipe : constant Natural := Ada.Strings.Fixed.Index (Rest, "|");
                        Uuid : constant String :=
                          Outline.Canonical_Id (Strip_WS (if Pipe = 0 then Rest else Rest (Rest'First .. Pipe - 1)));
                     begin
                        if Uuid /= "" and then R.O.By_Uuid.Contains (Uuid) then
                           Marks.Append
                             (Section_Mark'(Line => S.Line - 1, Uuid => To_Unbounded_String (Uuid)));
                        end if;
                     end;
                  elsif S.Lead and then Tok_Body'Length >= 2
                    and then Tok_Body (Tok_Body'First .. Tok_Body'First + 1) = "f:"
                  then
                     declare
                        Rest : constant String := Tok_Body (Tok_Body'First + 2 .. Tok_Body'Last);
                        Pipe : constant Natural := Ada.Strings.Fixed.Index (Rest, "|");
                        Uuid : constant String :=
                          Outline.Canonical_Id (Strip_WS (if Pipe = 0 then Rest else Rest (Rest'First .. Pipe - 1)));
                     begin
                        if (Pipe = 0 or else Rest (Pipe .. Rest'Last) = "|hide")
                          and then Uuid /= "" and then R.O.By_Uuid.Contains (Uuid)
                          and then not Seen_Fig.Contains (Uuid)
                        then
                           Seen_Fig.Insert (Uuid);
                           Fig_Marks.Append
                             (Section_Mark'(Line => S.End_Line - 1, Uuid => To_Unbounded_String (Uuid)));
                        end if;
                     end;
                  end if;
               end;
            end if;
         end loop;
      end if;

      --  Substitute every [[…]] token, then plant the page markers (a figure's marker closes the line that
      --  names it, a section's follows its heading).
      declare
         Acc   : constant Unbounded_String :=
           Substitute (R, Text, Src_Path, Opts.Literal_Code, Errors, Warnings);
      begin
         if Marks.Is_Empty and then Fig_Marks.Is_Empty then
            Files.Write_Text (Dst_Path, Acc);       --  nothing to plant: the text as it is
            return;
         end if;
         declare
            Lines : Line_Vectors.Vector := Split_Lines (Files.Chars (Acc) (1 .. Length (Acc)));
         begin
         for M of Fig_Marks loop
            if M.Line + 1 <= Natural (Lines.Length) then
               Append (Lines (M.Line + 1),
                       (if Opts.Markdown_Only then "<a id=""" & To_String (M.Uuid) & """></a>"
                        else " <!--raw-typst #pgan(""" & To_String (M.Uuid) & """)-->"));
            end if;
         end loop;
         for K in reverse 1 .. Natural (Marks.Length) loop
            declare
               M : Section_Mark renames Marks (K);
            begin
               Lines.Insert
                 (M.Line + 2,
                  To_Unbounded_String ("<!--raw-typst #pgan(""" &
                                       To_String (M.Uuid) & """)-->"));
            end;
         end loop;

         Files.Write_Text (Dst_Path, Join_Lines (Lines));
         end;
      end;
      end Run;
   begin
      Run;
   exception
      when E : Text_Error =>
         raise Text_Error with Src_Path & ": " & Ada.Exceptions.Exception_Message (E);
   end Materialize_File;

   --  Resolve every [[…]] token in Src_Path without writing anything, so the
   --  check subcommand can validate a book before any output is produced.
   procedure Check_File
     (R        : Tokens.Resolver;
      Src_Path : String;
      Units    : Str_Sets.Set;
      Opts     : Options;
      Errors   : in out Error_List;
      Warnings : in out Error_List) is

      procedure Run is
         Src  : constant Unbounded_String := Source_Text (R, Src_Path, Units, Opts, Errors, Warnings);
         Text : String renames Files.Chars (Src) (1 .. Length (Src));
         Ignored : constant Unbounded_String :=
           Substitute (R, Text, Src_Path, Opts.Literal_Code, Errors, Warnings);
      begin
         null;
      end Run;
   begin
      Run;
   exception
      when E : Text_Error =>
         raise Text_Error with Src_Path & ": " & Ada.Exceptions.Exception_Message (E);
   end Check_File;

   procedure Materialize_File
     (R        : Tokens.Resolver;
      Src_Path : String;
      Dst_Path : String;
      Errors   : in out Error_List) is
      Units    : Str_Sets.Set;
      Warnings : Error_List;
   begin
      Materialize_File (R, Src_Path, Dst_Path, Units, (others => False), Errors, Warnings);
   end Materialize_File;

   procedure Check_File
     (R        : Tokens.Resolver;
      Src_Path : String;
      Errors   : in out Error_List) is
      Units    : Str_Sets.Set;
      Warnings : Error_List;
   begin
      Check_File (R, Src_Path, Units, (others => False), Errors, Warnings);
   end Check_File;

end Materialize;
