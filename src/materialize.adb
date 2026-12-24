--  materialize.adb — the per-file pass, byte-identical to render.py.

with Ada.Exceptions;
with Ada.Unchecked_Deallocation;
with Ada.Strings.Fixed;

with Files;
with Outline;

package body Materialize is

   use type Outline.Kind;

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

   function Is_Heading (Line : String) return Boolean is
      N : Natural := 0;
      I : Natural := Line'First;
   begin
      while I <= Line'Last and then Line (I) = '#' loop
         N := N + 1;
         I := I + 1;
      end loop;
      if N < 2 or else N > 6 then
         return False;
      end if;
      if I > Line'Last then
         return False;
      end if;
      return Line (I) = ' ' or else Line (I) = ASCII.HT;
   end Is_Heading;

   -- ── scanning: tokens, escapes, code ─────────────────────────────────────

   --  A mask of the characters that are inside a fenced code block (lines between ``` or ~~~ fences, the fence
   --  lines themselves included) and, separately, inside an inline code span (`...` on one line).
   type Mask_Array is array (Natural range <>) of Boolean;

   type Mask_Access is access Mask_Array;
   procedure Free_Mask is new Ada.Unchecked_Deallocation (Mask_Array, Mask_Access);

   procedure Code_Masks
     (Text : String; Fenced, Inline : in out Mask_Array) is
      P          : Natural := Text'First;
      In_Fence   : Boolean := False;
      Fence_Ch   : Character := '`';
      Fence_Len  : Natural := 0;
   begin
      Fenced := [others => False];
      Inline := [others => False];
      while P <= Text'Last loop
         declare
            E : constant Natural := Ada.Strings.Fixed.Index (Text (P .. Text'Last), String'(1 => ASCII.LF));
            Line_End : constant Natural := (if E = 0 then Text'Last else E - 1);
            --  first non-blank, at most 3 blanks of indent
            I : Natural := P;
            Run : Natural := 0;
         begin
            while I <= Line_End and then I < P + 4 and then Text (I) = ' ' loop
               I := I + 1;
            end loop;
            if I <= Line_End and then (Text (I) = '`' or else Text (I) = '~') then
               declare
                  Ch : constant Character := Text (I);
                  J  : Natural := I;
               begin
                  while J <= Line_End and then Text (J) = Ch loop
                     J := J + 1;
                  end loop;
                  Run := J - I;
                  if In_Fence then
                     if Ch = Fence_Ch and then Run >= Fence_Len
                       and then Strip_WS (Text (J .. Line_End)) = ""
                     then
                        for K in P .. Line_End loop
                           Fenced (K) := True;
                        end loop;
                        In_Fence := False;
                        goto Next_Line;
                     end if;
                  elsif Run >= 3 and then I < P + 4
                    and then (Ch = '~' or else Ada.Strings.Fixed.Index (Text (J .. Line_End), "`") = 0)
                  then
                     In_Fence := True;
                     Fence_Ch := Ch;
                     Fence_Len := Run;
                     for K in P .. Line_End loop
                        Fenced (K) := True;
                     end loop;
                     goto Next_Line;
                  end if;
               end;
            end if;
            if In_Fence then
               for K in P .. Line_End loop
                  Fenced (K) := True;
               end loop;
            else
               --  inline code spans, within the line: a run of N backticks to the next run of exactly N
               declare
                  K : Natural := P;
               begin
                  while K <= Line_End loop
                     if Text (K) = '`' then
                        declare
                           S0 : constant Natural := K;
                           N  : Natural := 0;
                           M  : Natural;
                           Found : Boolean := False;
                        begin
                           while K <= Line_End and then Text (K) = '`' loop
                              N := N + 1;
                              K := K + 1;
                           end loop;
                           M := K;
                           while M <= Line_End loop
                              if Text (M) = '`' then
                                 declare
                                    L : Natural := 0;
                                    Q : Natural := M;
                                 begin
                                    while Q <= Line_End and then Text (Q) = '`' loop
                                       L := L + 1;
                                       Q := Q + 1;
                                    end loop;
                                    if L = N then
                                       for X in S0 .. Q - 1 loop
                                          Inline (X) := True;
                                       end loop;
                                       K := Q;
                                       Found := True;
                                       exit;
                                    end if;
                                    M := Q;
                                 end;
                              else
                                 M := M + 1;
                              end if;
                           end loop;
                           if not Found then
                              null;       --  an unmatched run of backticks is plain text
                           end if;
                        end;
                     else
                        K := K + 1;
                     end if;
                  end loop;
               end;
            end if;
            <<Next_Line>>
            exit when E = 0;
            P := E + 1;
         end;
      end loop;
   end Code_Masks;

   --  does the text have a run of three backticks or tildes?  (one pass; the code masks are needed only if it does)
   function Has_Fence (Text : String) return Boolean is
   begin
      for I in Text'First .. Text'Last - 2 loop
         if (Text (I) = '`' or else Text (I) = '~') and then Text (I + 1) = Text (I) and then Text (I + 2) = Text (I) then
            return True;
         end if;
      end loop;
      return False;
   end Has_Fence;

   function Headings (Text : String) return Heading_Vectors.Vector is
      Result  : Heading_Vectors.Vector;
      P       : Natural := Text'First;
      Fenced_P : Mask_Access := new Mask_Array (Text'Range);
      Inline_P : Mask_Access := new Mask_Array (Text'Range);
      Comment : Boolean := False;       -- inside <!-- at the start of the line
   begin
      Code_Masks (Text, Fenced_P.all, Inline_P.all);
      while P <= Text'Last loop
         declare
            E : Natural := P;
            H : Natural := P;
         begin
            while E <= Text'Last and then Text (E) /= ASCII.LF loop
               E := E + 1;
            end loop;
            if not Comment and then not Fenced_P (P) then
               while H < E and then Text (H) = '#' loop
                  H := H + 1;
               end loop;
               if H - P in 1 .. 6 and then H < E and then (Text (H) = ' ' or else Text (H) = ASCII.HT) then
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
                                      Text  => To_Unbounded_String (Strip_WS (Body_Text (Body_Text'First .. Last)))));
                  end;
               end if;
            end if;
            --  where the next line starts: inside a comment or not
            for K in P .. E - 1 loop
               if not Fenced_P (K) and then not Inline_P (K) then
                  if not Comment and then K + 3 <= E - 1 and then Text (K .. K + 3) = "<!--" then
                     Comment := True;
                  elsif Comment and then K + 2 <= E - 1 and then Text (K .. K + 2) = "-->" then
                     Comment := False;
                  end if;
               end if;
            end loop;
            P := E + 1;
         end;
      end loop;
      Free_Mask (Fenced_P);
      Free_Mask (Inline_P);
      return Result;
   end Headings;

   function Scan (Text : String; Literal_Code : Boolean; Want_Text : Boolean := True) return Segment_Vectors.Vector is
      --  the code masks are needed only when the text has a fence or the book asks for literal code
      Need_Masks : constant Boolean := Text'Length > 0 and then (Literal_Code or else Has_Fence (Text));
      Fenced_P : Mask_Access := new Mask_Array (Text'First .. (if Need_Masks then Text'Last else Text'First - 1));
      Inline_P : Mask_Access := new Mask_Array (Text'First .. (if Need_Masks then Text'Last else Text'First - 1));
      Fenced : Mask_Array renames Fenced_P.all;
      Inline : Mask_Array renames Inline_P.all;
      Result : Segment_Vectors.Vector;
      Lit    : Unbounded_String;       -- the literal text collected since the last token
      P      : Natural := Text'First;
      Line   : Natural := 1;
      Line_Start : Natural := Text'First;

      procedure Flush is
      begin
         if Length (Lit) > 0 then
            Result.Append (Segment'(Is_Token => False, Text => Lit, Line => 0, Col => 0, Heading => False, Lead => False, End_Line => 0));
            Lit := Null_Unbounded_String;
         end if;
      end Flush;

      procedure Put (S : String) is
      begin
         if Want_Text then
            Append (Lit, S);
         end if;
      end Put;

      function Is_Fenced (K : Natural) return Boolean is
      begin
         return Need_Masks and then Fenced (K);
      end Is_Fenced;

      function Is_Literal (K : Natural) return Boolean is
      begin
         return Literal_Code and then (Fenced (K) or else Inline (K));
      end Is_Literal;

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
   begin
      if Text'Length = 0 then
         Free_Mask (Fenced_P);
         Free_Mask (Inline_P);
         return Result;
      end if;
      if Need_Masks then
         Code_Masks (Text, Fenced, Inline);
      end if;
      while P <= Text'Last loop
         if Text (P) /= ASCII.LF and then Text (P) /= '\' and then Text (P) /= '{' then
            --  plain text: a run of it is copied at once
            declare
               Q : Natural := P + 1;
            begin
               while Q <= Text'Last and then Text (Q) /= ASCII.LF and then Text (Q) /= '\' and then Text (Q) /= '{' loop
                  Q := Q + 1;
               end loop;
               Put (Text (P .. Q - 1));
               P := Q;
            end;
         elsif Text (P) = ASCII.LF then
            Put (String'(1 => ASCII.LF));
            Line := Line + 1;
            P := P + 1;
            Line_Start := P;
         elsif Need_Masks and then Is_Literal (P) then
            Put (String'(1 => Text (P)));
            P := P + 1;
         elsif Text (P) = '\' then
            --  a run of backslashes directly before {{ : an odd run escapes the braces (\{{ is a literal {{),
            --  an even run is half as many backslashes and then a token
            declare
               K : Natural := P;
            begin
               while K <= Text'Last and then Text (K) = '\' and then not (Need_Masks and then Is_Literal (K)) loop
                  K := K + 1;
               end loop;
               if K < Text'Last and then Text (K) = '{' and then Text (K + 1) = '{' and then not (Need_Masks and then Is_Literal (K)) then
                  declare
                     N : constant Natural := K - P;
                  begin
                     for X in 1 .. N / 2 loop
                        Put ("\");
                     end loop;
                     if N mod 2 = 1 then
                        Put ("{{");
                        P := K + 2;
                     else
                        P := K;
                     end if;
                  end;
               else
                  Put (Text (P .. K - 1));
                  P := K;
               end if;
            end;
         elsif P < Text'Last and then Text (P + 1) = '{' then
            declare
               Q : constant Natural := Ada.Strings.Fixed.Index (Text (P + 2 .. Text'Last), "}}");
            begin
               if Q = 0 then
                  Put ("{{");
                  P := P + 2;
               else
                  Flush;
                  declare
                     Lead : Boolean := True;
                     End_Line : Natural := Line;
                  begin
                     for K in Line_Start .. P - 1 loop
                        if Text (K) not in ' ' | '*' | '_' | '>' | ASCII.HT then
                           Lead := False;
                           exit;
                        end if;
                     end loop;
                     for K in P .. Q loop
                        if Text (K) = ASCII.LF then
                           End_Line := End_Line + 1;
                        end if;
                     end loop;
                     Result.Append
                       (Segment'(Is_Token => True, Text => To_Unbounded_String (Text (P + 2 .. Q - 1)),
                                 Line => Line, Col => P - Line_Start + 1,
                                 Heading => Heading_Line and then End_Line = Line and then not Is_Fenced (P),
                                 Lead => Lead, End_Line => End_Line));
                     Line := End_Line;
                  end;
                  --  keep Line_Start right when the token spanned lines
                  for K in P .. Q loop
                     if Text (K) = ASCII.LF then
                        Line_Start := K + 1;
                     end if;
                  end loop;
                  P := Q + 2;
               end if;
            end;
         else
            Put (String'(1 => Text (P)));
            P := P + 1;
         end if;
      end loop;
      Flush;
      Free_Mask (Fenced_P);
      Free_Mask (Inline_P);
      return Result;
   end Scan;

   --  The plain Markdown copy has no Typst in it: the <!--raw-typst ...--> comments the author wrote (page breaks,
   --  layout) are taken out, except inside fenced code and code spans, where they are text.
   function Strip_Raw_Typst (Text : String) return Unbounded_String is
      Fenced_P : Mask_Access := new Mask_Array (Text'Range);
      Inline_P : Mask_Access := new Mask_Array (Text'Range);
      Fenced : Mask_Array renames Fenced_P.all;
      Inline : Mask_Array renames Inline_P.all;
      Result : Unbounded_String;
      P      : Natural := Text'First;
      Open   : constant String := "<!--raw-typst";
   begin
      if Text'Length = 0 then
         Free_Mask (Fenced_P);
         Free_Mask (Inline_P);
         return Null_Unbounded_String;
      end if;
      Code_Masks (Text, Fenced, Inline);
      while P <= Text'Last loop
         if P + Open'Length - 1 <= Text'Last and then Text (P .. P + Open'Length - 1) = Open
           and then not Fenced (P) and then not Inline (P)
         then
            declare
               Q : constant Natural := Ada.Strings.Fixed.Index (Text (P .. Text'Last), "-->");
            begin
               if Q = 0 then
                  Append (Result, Text (P));
                  P := P + 1;
               else
                  P := Q + 3;
                  --  a comment that was a line of its own leaves no blank line behind
                  if P <= Text'Last and then Text (P) = ASCII.LF
                    and then (Length (Result) = 0 or else Element (Result, Length (Result)) = ASCII.LF)
                  then
                     P := P + 1;
                  end if;
               end if;
            end;
         else
            Append (Result, Text (P));
            P := P + 1;
         end if;
      end loop;
      Free_Mask (Fenced_P);
      Free_Mask (Inline_P);
      return Result;
   end Strip_Raw_Typst;

   -- ── token substitution ───────────────────────────────────────────────────

   --  Replace every {{…}} token in Text with its resolved value, appending one
   --  "path:line: message" entry to Errors per unresolvable token (and one to Warnings per token
   --  that resolved with a warning).  The output is not yet the final file: section page markers are
   --  planted by the caller.
   function Substitute
     (R : Tokens.Resolver; Text : String; Src_Path : String; Literal_Code : Boolean;
      Errors : in out Error_List; Warnings : in out Error_List) return Unbounded_String is

      Acc  : Unbounded_String;
      Segs : constant Segment_Vectors.Vector := Scan (Text, Literal_Code);
      Paged : Unbounded_String;   -- the ids that carry their page in the paragraph being written (xref of the build block)

      --  one reference of a chapter or a section (the entries that carry a page marker) with nothing after the id: {{c:id00042}}, {{s2:id00101}}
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
   begin
      for Ix in Segs.First_Index .. Segs.Last_Index loop
         declare
            S : constant Segment := Segs (Ix);
         begin
         if not S.Is_Token then
            if Ada.Strings.Fixed.Index (To_String (S.Text), (1 => Character'Val (10), 2 => Character'Val (10))) > 0 then
               Paged := Null_Unbounded_String;
            end if;
            Append (Acc, S.Text);
         else
            declare
               Rendered : Unbounded_String;
               Where    : constant String := Src_Path & ":" & Ada.Strings.Fixed.Trim (Natural'Image (S.Line), Ada.Strings.Left) & ": ";
            begin
               begin
                  Tokens.Set_Position (Src_Path, S.Line, S.Col);
                  declare
                     Body_Text : constant String := To_String (S.Text);
                     Flagged   : Unbounded_String := To_Unbounded_String (Body_Text);
                  begin
                     --  xref in the build block: every reference in running prose carries its page, once to the
                     --  paragraph; not in headings, not the chapter of "Chapter 3 §2" (the section carries it), not
                     --  a possessive ("{{c:id}}'s").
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
                             and then To_String (Segs (Ix + 2).Text) (1) = 's';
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
                     Append (Rendered, Tokens.Resolve (R, To_String (Flagged)));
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
                        Append (Rendered, "{{ERROR:" & Msg & "}}");
                     end;
               end;
               Append (Acc, Rendered);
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

      --  the section tokens of the heading lines (## {{s:id}} Title), found by walking the lines: a heading line
      --  is looked at for "{{s:" (not escaped, not in a code span or fence), nothing else is read
      procedure Find_Sections is
         P         : Natural := Text'First;
         Line      : Natural := 0;
         In_Fence  : Boolean := False;
         Fence_Ch  : Character := '`';
         Fence_Len : Natural := 0;
      begin
         while P <= Text'Last loop
            declare
               E : Natural := P;
            begin
               while E <= Text'Last and then Text (E) /= ASCII.LF loop
                  E := E + 1;
               end loop;
               Line := Line + 1;
               declare
                  Last : constant Natural := E - 1;       --  the line is Text (P .. Last)
                  I    : Natural := P;
                  Fn   : Natural := 0;
               begin
                  --  fences
                  while I <= Last and then I < P + 4 and then Text (I) = ' ' loop
                     I := I + 1;
                  end loop;
                  if I <= Last and then (Text (I) = '`' or else Text (I) = '~') then
                     declare
                        Ch : constant Character := Text (I);
                        J  : Natural := I;
                     begin
                        while J <= Last and then Text (J) = Ch loop
                           J := J + 1;
                        end loop;
                        if In_Fence then
                           if Ch = Fence_Ch and then J - I >= Fence_Len and then Strip_WS (Text (J .. Last)) = "" then
                              In_Fence := False;
                           end if;
                           Fn := 1;
                        elsif J - I >= 3 and then (Ch = '~' or else Ada.Strings.Fixed.Index (Text (J .. Last), "`") = 0) then
                           In_Fence := True;
                           Fence_Ch := Ch;
                           Fence_Len := J - I;
                           Fn := 1;
                        end if;
                     end;
                  end if;
                  if Fn = 0 and then not In_Fence and then Last > P and then Text (P) = '#' then
                     --  a heading: ## to ######, a blank, then the title
                     declare
                        H : Natural := P;
                     begin
                        while H <= Last and then Text (H) = '#' loop
                           H := H + 1;
                        end loop;
                        if H - P in 2 .. 6 and then H <= Last and then (Text (H) = ' ' or else Text (H) = ASCII.HT) then
                           --  the first {{s: that is not escaped and not in a code span
                           declare
                              K     : Natural := H;
                              Ticks : Natural := 0;
                           begin
                              while K + 3 <= Last loop
                                 if Text (K) = '`' then
                                    Ticks := Ticks + 1;
                                 elsif Text (K) = '{' and then Text (K + 1) = '{' and then Text (K + 2) = 's' and then Text (K + 3) = ':' then
                                    declare
                                       Bs : Natural := 0;
                                       B  : Natural := K;
                                    begin
                                       while B > P and then Text (B - 1) = '\' loop
                                          Bs := Bs + 1;
                                          B := B - 1;
                                       end loop;
                                       if Bs mod 2 = 0 and then not (Literal_Code and then Ticks mod 2 = 1) then
                                          declare
                                             Q : constant Natural := Ada.Strings.Fixed.Index (Text (K + 4 .. Last), "}}");
                                          begin
                                             if Q /= 0 then
                                                declare
                                                   Rest : constant String := Text (K + 4 .. Q - 1);
                                                   Pipe : constant Natural := Ada.Strings.Fixed.Index (Rest, "|");
                                                   Uuid : constant String :=
                                                     Outline.Canonical_Id (Strip_WS (if Pipe = 0 then Rest else Rest (Rest'First .. Pipe - 1)));
                                                begin
                                                   if R.O.By_Uuid.Contains (Uuid)
                                                     and then Units.Contains (To_String (R.O.Rows (R.O.By_Uuid.Element (Uuid)).Parent))
                                                     and then R.O.Rows (R.O.By_Uuid.Element (Uuid)).K = Outline.Section
                                                   then
                                                      Found.Append (Seg'(First => Line, Idx => R.O.By_Uuid.Element (Uuid)));
                                                   end if;
                                                end;
                                             end if;
                                          end;
                                          exit;       --  the first one counts
                                       end if;
                                    end;
                                 end if;
                                 K := K + 1;
                              end loop;
                           end;
                        end if;
                     end;
                  end if;
               end;
               P := E + 1;
            end;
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
      Raw : constant Unbounded_String := Files.Read_Text (Src_Path);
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
   end Source_Text;

   procedure Materialize_File
     (R        : Tokens.Resolver;
      Src_Path : String;
      Dst_Path : String;
      Units    : Str_Sets.Set;
      Opts     : Options;
      Errors   : in out Error_List;
      Warnings : in out Error_List) is

      Src   : constant Unbounded_String := Source_Text (R, Src_Path, Units, Opts, Errors, Warnings);
      Text  : String renames Files.Chars (Src) (1 .. Length (Src));

      Marks    : Mark_Vectors.Vector;     --  planted after a section heading (the line after the blank one)
      Fig_Marks : Mark_Vectors.Vector;    --  planted at the end of the line that starts with a figure's token
      Seen_Fig : Str_Sets.Set;
   begin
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
                        if Pipe = 0 and then Uuid /= "" and then R.O.By_Uuid.Contains (Uuid)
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

      --  Substitute every {{…}} token, then plant the page markers (a figure's marker closes the line that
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
               Append (Lines (M.Line + 1), " <!--raw-typst #pgan(""" & To_String (M.Uuid) & """)-->");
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
   end Materialize_File;

   --  Resolve every {{…}} token in Src_Path without writing anything, so the
   --  check subcommand can validate a book before any output is produced.
   procedure Check_File
     (R        : Tokens.Resolver;
      Src_Path : String;
      Units    : Str_Sets.Set;
      Opts     : Options;
      Errors   : in out Error_List;
      Warnings : in out Error_List) is
      Src  : constant Unbounded_String := Source_Text (R, Src_Path, Units, Opts, Errors, Warnings);
      Text : String renames Files.Chars (Src) (1 .. Length (Src));
      Ignored : constant Unbounded_String :=
        Substitute (R, Text, Src_Path, Opts.Literal_Code, Errors, Warnings);
   begin
      null;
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
