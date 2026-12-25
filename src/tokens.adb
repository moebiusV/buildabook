--  tokens.adb — the [[token]] resolver and TOC generator, a faithful port of
--  render.py's resolve_token / _resolve_stack / _resolve_chapter_list /
--  generate_toc / join_and, so substituted prose and the TOC match byte for
--  byte.

with Ada.Strings.Fixed;

package body Tokens is

   use type Outline.Kind;

   --  UTF-8 for U+2014 EM DASH and U+00A7 SECTION SIGN, as explicit bytes so
   --  the source encoding can never change them.
   Em_Dash      : constant String :=
     Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#94#);
   Section_Sign : constant String :=
     Character'Val (16#C2#) & Character'Val (16#A7#);

   Pending_Warning : Unbounded_String;
   Foreign_Refs    : Natural := 0;

   function Foreign_Page_Refs return Natural is (Foreign_Refs);
   procedure Reset_Foreign_Page_Refs is
   begin
      Foreign_Refs := 0;
   end Reset_Foreign_Page_Refs;

   function Take_Warning return String is
      W : constant String := To_String (Pending_Warning);
   begin
      Pending_Warning := Null_Unbounded_String;
      return W;
   end Take_Warning;

   function Is_Space (C : Character) return Boolean is
   begin
      return C = ' ' or else C = Character'Val (9)   -- HTAB
        or else C = Character'Val (10)               -- LF
        or else C = Character'Val (11)               -- VT
        or else C = Character'Val (12)               -- FF
        or else C = Character'Val (13);              -- CR
   end Is_Space;

   --  Python str.strip(): strip leading/trailing whitespace.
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

   function Dec (N : Natural) return String is
   begin
      return Ada.Strings.Fixed.Trim (Natural'Image (N), Ada.Strings.Left);
   end Dec;

   function Has_Flag (Flags : Str_Vectors.Vector; F : String) return Boolean is
   begin
      for I in 1 .. Natural (Flags.Length) loop
         if To_String (Flags (I)) = F then
            return True;
         end if;
      end loop;
      return False;
   end Has_Flag;

   -- ── join_and ─────────────────────────────────────────────────────────────

   function Join_And (Items : Str_Vectors.Vector) return String is
      B : Unbounded_String;
   begin
      case Natural (Items.Length) is
         when 0 =>
            return "";
         when 1 =>
            return To_String (Items (1));
         when 2 =>
            return To_String (Items (1)) & " and " & To_String (Items (2));
         when others =>
            for I in 1 .. Natural (Items.Length) loop
               if I > 1 then
                  if I = Natural (Items.Length) then
                     Append (B, ", and ");
                  else
                     Append (B, ", ");
                  end if;
               end if;
               Append (B, Items (I));
            end loop;
            return To_String (B);
      end case;
   end Join_And;

   -- ── TOC ──────────────────────────────────────────────────────────────────

   function Toc_Text (E : Outline.Row) return String is
   begin
      return Outline.Heading (E, Separator => " " & Em_Dash & " ", With_Title => not E.Suppress_Title);
   end Toc_Text;

   function Generate_Toc (R : Resolver; All_Volumes : Boolean := False) return String is
      Lines : Str_Vectors.Vector;
   begin
      for I in 1 .. Natural (R.O.Rows.Length) loop
         declare
            E : Outline.Row renames R.O.Rows (I);
         begin
            if R.O.Has_Volumes and then not All_Volumes and then E.Volume /= R.Current_Vol then
               null;      --  the contents of a volume list that volume only; [[toc:all]] lists them all
            elsif E.Toc then
               case E.K is
                  when Outline.Volume =>
                     if All_Volumes then
                        if Natural (Lines.Length) > 0 then
                           Lines.Append (Null_Unbounded_String);
                        end if;
                        Lines.Append (To_Unbounded_String ("### " & Toc_Text (E)));
                     end if;
                  when Outline.Part =>
                     if Natural (Lines.Length) > 0 then
                        Lines.Append (Null_Unbounded_String);
                     end if;
                     Lines.Append
                       (To_Unbounded_String ("**" & Toc_Text (E) & "**"));
                  when Outline.Chapter | Outline.Division =>
                     Lines.Append (To_Unbounded_String ("- " & Toc_Text (E)));
                  when others =>
                     null;   -- sections and sub-entries are omitted
               end case;
            end if;
         end;
      end loop;

      declare
         Joined : Unbounded_String;
      begin
         for I in 1 .. Natural (Lines.Length) loop
            if I > 1 then
               Append (Joined, ASCII.LF);
            end if;
            Append (Joined, Lines (I));
         end loop;
         return Strip_WS (To_String (Joined));
      end;
   end Generate_Toc;

   --  The id of an id as written in the text, which may carry a slug.  A slug that is not the one the outline gives
   --  the entry is worth a warning (the text is out of date, or names another entry than it means), never an error.
   function Key_Of (R : Resolver; Written : String) return String is
      Id   : constant String := Outline.Canonical_Id (Written);
      Slug : constant String := Outline.Slug_Of (Written);
   begin
      if Slug /= "" and then R.O.By_Uuid.Contains (Id) then
         declare
            Have : constant String := To_String (R.O.Rows (R.O.By_Uuid.Element (Id)).Slug);
         begin
            if Have /= "" and then Have /= Slug then
               Pending_Warning := To_Unbounded_String
                 ("the reference says " & Written & " and the outline says " & Id & "-" & Have);
            end if;
         end;
      end if;
      return Id;
   end Key_Of;

   -- ── cc: chapter list ─────────────────────────────────────────────────────

   function Resolve_Chapter_List
     (R : Resolver; Uuid_List : String; Sort_Flag : Boolean) return String is
      Recs  : Outline.Row_Vectors.Vector;
      Start : Natural := Uuid_List'First;
      I     : Natural;
   begin
      loop
         I := Ada.Strings.Fixed.Index (Uuid_List (Start .. Uuid_List'Last), ",");
         declare
            Part : constant String :=
              (if I = 0 then Uuid_List (Start .. Uuid_List'Last)
               else Uuid_List (Start .. I - 1));
            U : constant String := Key_Of (R, Strip_WS (Part));
         begin
            if U /= "" then
               if not R.O.By_Uuid.Contains (U) then
                  raise Tokens_Error with "UUID not in outline: cc:" & U;
               end if;
               declare
                  E : Outline.Row renames R.O.Rows (R.O.By_Uuid.Element (U));
               begin
                  if E.K /= Outline.Chapter then
                     raise Tokens_Error with
                       "cc: token expects chapters, but UUID " & U &
                       " is a " & E.K'Image;
                  end if;
                  Recs.Append (E);
               end;
            end if;
         end;
         exit when I = 0;
         Start := I + 1;
      end loop;

      if Natural (Recs.Length) = 0 then
         raise Tokens_Error with "Empty chapter list in token";
      end if;

      if Sort_Flag then
         for J in 2 .. Natural (Recs.Length) loop
            declare
               Key : constant Outline.Row := Recs (J);
               K   : Natural := J;
            begin
               while K > 1 and then Recs (K - 1).N > Key.N loop
                  Recs (K) := Recs (K - 1);
                  K := K - 1;
               end loop;
               Recs (K) := Key;
            end;
         end loop;
      end if;

      declare
         Same        : Boolean := True;
         First_Label : constant String := To_String (Recs (1).Label);
      begin
         for J in 2 .. Natural (Recs.Length) loop
            if To_String (Recs (J).Label) /= First_Label then
               Same := False;
               exit;
            end if;
         end loop;

         if Same then
            declare
               Nums : Str_Vectors.Vector;
            begin
               for J in 1 .. Natural (Recs.Length) loop
                  Nums.Append
                    (To_Unbounded_String
                       (Outline.Number_Text (Recs (J))));
               end loop;
               declare
                  Joined : constant String := Join_And (Nums);
               begin
                  if First_Label = "" then
                     return Joined;
                  end if;
                  if Natural (Recs.Length) > 1 then
                     return First_Label & "s " & Joined;
                  else
                     return First_Label & " " & Joined;
                  end if;
               end;
            end;
         else
            declare
               Disps : Str_Vectors.Vector;
            begin
               for J in 1 .. Natural (Recs.Length) loop
                  Disps.Append (To_Unbounded_String (Outline.Display (Recs (J))));
               end loop;
               return Join_And (Disps);
            end;
         end if;
      end;
   end Resolve_Chapter_List;

   -- ── the pre-scan of a set: index markers, notes, citations, bibliography ──────────────────────────────

   US : constant Character := Character'Val (31);   -- joins the levels of an index path (below every printable)
   En_Dash : constant String := Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#93#);

   Cur_File : Unbounded_String;
   Cur_Line : Natural := 0;
   Cur_Col  : Natural := 0;

   procedure Set_Position (File : String; Line : Natural; Col : Natural) is
   begin
      Cur_File := To_Unbounded_String (File);
      Cur_Line := Line;
      Cur_Col := Col;
   end Set_Position;

   function To_Low (S : String) return String is
      Result : String (S'Range);
   begin
      for I in S'Range loop
         Result (I) := (if S (I) in 'A' .. 'Z' then Character'Val (Character'Pos (S (I)) + 32) else S (I));
      end loop;
      return Result;
   end To_Low;

   function Occ_Id (Prefix : String; Volume : String; File : String; Line : Natural; Col : Natural) return String is
      First : Natural := File'First;
      Base  : Unbounded_String;
   begin
      for I in File'Range loop
         if File (I) = '/' then
            First := I + 1;
         end if;
      end loop;
      for I in First .. File'Last loop
         Append (Base, (if File (I) in 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' then File (I) else '_'));
      end loop;
      return Prefix & Volume & "_" & To_String (Base) & "_" & Dec (Line) & "_" & Dec (Col);
   end Occ_Id;

   function After_Colon (B : String; Prefix : String) return String is
   begin
      return Strip_WS (B (B'First + Prefix'Length .. B'Last));
   end After_Colon;

   function Starts (B : String; Prefix : String) return Boolean is
   begin
      return B'Length >= Prefix'Length and then B (B'First .. B'First + Prefix'Length - 1) = Prefix;
   end Starts;

   function Split_On (S : String; Sep : Character) return Str_Vectors.Vector is
      V     : Str_Vectors.Vector;
      Start : Natural := S'First;
   begin
      for I in S'Range loop
         if S (I) = Sep then
            V.Append (To_Unbounded_String (Strip_WS (S (Start .. I - 1))));
            Start := I + 1;
         end if;
      end loop;
      V.Append (To_Unbounded_String (Strip_WS (S (Start .. S'Last))));
      return V;
   end Split_On;

   function Parse_Bib (Text : String) return Bib_Entry is
      E  : Bib_Entry;
      Sp : Natural := 0;
   begin
      for I in Text'Range loop
         if Text (I) = ' ' or else Text (I) = ASCII.HT or else Text (I) = ASCII.LF then
            Sp := I;
            exit;
         end if;
      end loop;
      if Sp = 0 then
         raise Tokens_Error with "bib: needs a key and fields: [[bib:key author=...; title=...; year=...]]";
      end if;
      E.Key := To_Unbounded_String (Text (Text'First .. Sp - 1));
      for F of Split_On (Text (Sp + 1 .. Text'Last), ';') loop
         declare
            S  : constant String := To_String (F);
            Eq : constant Natural := Ada.Strings.Fixed.Index (S, "=");
         begin
            if S /= "" then
               if Eq = 0 then
                  raise Tokens_Error with "bib:" & To_String (E.Key) & ": a field is name=value, got '" & S & "'";
               end if;
               declare
                  Name : constant String := To_Low (Strip_WS (S (S'First .. Eq - 1)));
                  Val  : constant Unbounded_String := To_Unbounded_String (Strip_WS (S (Eq + 1 .. S'Last)));
               begin
                  if Name = "author" then E.Author := Val;
                  elsif Name = "title" then E.Title := Val;
                  elsif Name = "year" then E.Year := Val;
                  elsif Name = "place" then E.Place := Val;
                  elsif Name = "publisher" then E.Publisher := Val;
                  elsif Name = "address" then E.Address := Val;
                  elsif Name = "note" then E.Note := Val;
                  else
                     raise Tokens_Error with
                       "bib:" & To_String (E.Key) & ": unknown field '" & Name
                       & "' (author, title, year, place, publisher, address, note)";
                  end if;
               end;
            end if;
         end;
      end loop;
      return E;
   end Parse_Bib;

   procedure Register_Token
     (R : in out Resolver; Token_Body : String; Volume, Unit, Section, File : String; Line, Col : Natural)
   is
      B : constant String := Strip_WS (Token_Body);

      procedure Add (O : Occurrence) is
      begin
         R.Occs.Append (O);
         R.Occ_By_Id.Include (To_String (O.Id), Positive (R.Occs.Length));
      end Add;

      Base : Occurrence :=
        (Kind => Occ_Index, Id => Null_Unbounded_String, Volume => To_Unbounded_String (Volume),
         Unit => To_Unbounded_String (Unit), Section => To_Unbounded_String (Section),
         Text => Null_Unbounded_String, Flags => Null_Unbounded_String, Number => 0);
   begin
      if Starts (B, "fn:") then
         Base.Kind := Occ_Note;
         Base.Id := To_Unbounded_String (Occ_Id ("fn", Volume, File, Line, Col));
         Base.Text := To_Unbounded_String (After_Colon (B, "fn:"));
         --  the numbering restarts at each chapter, or at each volume
         declare
            Scope : constant String := (if R.Notes_Per_Volume then Volume else Unit);
         begin
            if To_String (R.Note_Scope) /= Scope then
               R.Note_Scope := To_Unbounded_String (Scope);
               R.Note_Count := 0;
            end if;
            R.Note_Count := R.Note_Count + 1;
            Base.Number := R.Note_Count;
         end;
         Add (Base);
      elsif Starts (B, "ix:") then
         declare
            Parts : constant Str_Vectors.Vector := Split_On (After_Colon (B, "ix:"), '|');
            Fl    : Unbounded_String;
         begin
            if Parts (1) = Null_Unbounded_String then
               raise Tokens_Error with "ix: needs a term: [[ix:term]], [[ix:main!sub]]";
            end if;
            for K in 2 .. Natural (Parts.Length) loop
               declare
                  F : constant String := To_String (Parts (K));
               begin
                  if not (F = "start" or else F = "end"
                          or else (Starts (F, "see:") and then F'Length > 4)
                          or else (Starts (F, "seealso:") and then F'Length > 8))
                  then
                     raise Tokens_Error with
                       "ix: unknown flag '" & F & "' (start, end, see:Term, seealso:Term)";
                  end if;
                  Append (Fl, "|" & F);
               end;
            end loop;
            Base.Kind := Occ_Index;
            Base.Id := To_Unbounded_String (Occ_Id ("ix", Volume, File, Line, Col));
            Base.Text := Parts (1);
            Base.Flags := Fl;
            Add (Base);
         end;
      elsif Starts (B, "cite:") then
         declare
            Parts : constant Str_Vectors.Vector := Split_On (After_Colon (B, "cite:"), '|');
         begin
            Base.Kind := Occ_Cite;
            Base.Id := To_Unbounded_String (Occ_Id ("ct", Volume, File, Line, Col));
            Base.Text := Parts (1);
            for K in 2 .. Natural (Parts.Length) loop
               declare
                  F : constant String := To_String (Parts (K));
               begin
                  if Starts (F, "p:") then
                     Base.Flags := To_Unbounded_String (Strip_WS (F (F'First + 2 .. F'Last)));
                  else
                     raise Tokens_Error with "cite: unknown flag '" & F & "' (p:PAGE)";
                  end if;
               end;
            end loop;
            Add (Base);
         end;
      elsif Starts (B, "bib:") then
         declare
            E : constant Bib_Entry := Parse_Bib (After_Colon (B, "bib:"));
         begin
            if R.Bib.Contains (To_String (E.Key)) then
               raise Tokens_Error with "duplicate bibliography key " & To_String (E.Key);
            end if;
            R.Bib.Insert (To_String (E.Key), E);
         end;
      elsif B = "notes" or else Starts (B, "notes:") then
         R.Seen_Notes_Token := True;
      elsif B = "references" or else Starts (B, "references|") then
         R.Seen_Refs_Token := True;
      end if;
   end Register_Token;

   function Surname_Of (Author : String) return String is
      Comma : constant Natural := Ada.Strings.Fixed.Index (Author, ",");
   begin
      if Comma /= 0 then
         return Strip_WS (Author (Author'First .. Comma - 1));
      end if;
      for I in reverse Author'Range loop
         if Author (I) = ' ' then
            return Author (I + 1 .. Author'Last);
         end if;
      end loop;
      return Author;
   end Surname_Of;

   --  "Knuth", "Knuth and Morris", "Knuth et al."
   function Author_Names (Author : String) return String is
      Names : Str_Vectors.Vector;
      Start : Natural := Author'First;
      I     : Natural := Author'First;
   begin
      while I <= Author'Last loop
         if I + 4 <= Author'Last and then Author (I .. I + 4) = " and " then
            Names.Append (To_Unbounded_String (Surname_Of (Strip_WS (Author (Start .. I - 1)))));
            I := I + 5;
            Start := I;
         else
            I := I + 1;
         end if;
      end loop;
      Names.Append (To_Unbounded_String (Surname_Of (Strip_WS (Author (Start .. Author'Last)))));
      case Natural (Names.Length) is
         when 1 => return To_String (Names (1));
         when 2 => return To_String (Names (1)) & " and " & To_String (Names (2));
         when others => return To_String (Names (1)) & " et al.";
      end case;
   end Author_Names;

   procedure Finish_Pre_Scan (R : in out Resolver) is
      Sorted : Str_Maps.Map;       -- sort string -> key
      N      : Natural := 0;
      Prev_Group : Unbounded_String;
      Suffix : Character := 'a';
   begin
      for I in 1 .. Natural (R.O.Rows.Length) loop
         if R.O.Rows (I).K = Outline.Volume then
            R.Vol_Rows.Append (I);
         end if;
      end loop;
      for Cur in R.Bib.Iterate loop
         declare
            E : constant Bib_Entry := Bib_Maps.Element (Cur);
         begin
            Sorted.Include
              (To_Low (Surname_Of (To_String (E.Author))) & US & To_String (E.Year) & US
               & To_Low (To_String (E.Title)) & US & To_String (E.Key), To_String (E.Key));
         end;
      end loop;
      for Cur in Sorted.Iterate loop
         N := N + 1;
         R.Bib (Str_Maps.Element (Cur)).Number := N;
      end loop;
      --  the same author and year for several entries: a, b, c in the order of the list
      declare
         Count : Str_Maps.Map;      -- group -> count
      begin
         for Cur in R.Bib.Iterate loop
            declare
               E : constant Bib_Entry := Bib_Maps.Element (Cur);
               G : constant String := To_Low (Author_Names (To_String (E.Author))) & US & To_String (E.Year);
            begin
               Count.Include (G, Dec ((if Count.Contains (G) then Natural'Value (Count.Element (G)) else 0) + 1));
            end;
         end loop;
         for Cur in Sorted.Iterate loop
            declare
               K : constant String := Str_Maps.Element (Cur);
               E : Bib_Entry renames R.Bib (K);
               G : constant String := To_Low (Author_Names (To_String (E.Author))) & US & To_String (E.Year);
            begin
               if Natural'Value (Count.Element (G)) > 1 then
                  if To_String (Prev_Group) /= G then
                     Prev_Group := To_Unbounded_String (G);
                     Suffix := 'a';
                  end if;
                  E.Suffix := To_Unbounded_String (String'(1 => Suffix));
                  Suffix := Character'Succ (Suffix);
               end if;
            end;
         end loop;
      end;
   end Finish_Pre_Scan;

   --  the page of an anchor of the set, from the page maps; "?" (and a warning) when it is not known yet
   function Page_Of (R : Resolver; Id : String) return String is
   begin
      Foreign_Refs := Foreign_Refs + 1;
      if R.Page_Map.Contains (Id) then
         return R.Page_Map.Element (Id);
      end if;
      Pending_Warning := To_Unbounded_String
        ("page numbers of the index, notes or references are not known yet; written as ? "
         & "(build the PDFs, then the volume again)");
      return "?";
   end Page_Of;

   type Place is record
      Volume : Unbounded_String;
      Label  : Unbounded_String;
      Key    : Natural;
   end record;
   package Place_Vectors is new Ada.Containers.Vectors (Positive, Place);

   --  "Vol 1: 3, 5, 7-9; Vol 2: 12" (pages, numerically) or "Vol 1 §2.1; Vol 2 Chapter 3" (document order)
   function Join_Places (R : Resolver; Places : Place_Vectors.Vector; Pages : Boolean) return String is
      Result : Unbounded_String;
   begin
      for VI of R.Vol_Rows loop
         declare
            V : Outline.Row renames R.O.Rows (VI);
         begin
            declare
               Mine : Place_Vectors.Vector;
               Text : Unbounded_String;
            begin
               for P of Places loop
                  if P.Volume = V.Uuid then
                     Mine.Append (P);
                  end if;
               end loop;
               if not Mine.Is_Empty then
                  if Pages then          --  a stable insertion sort by page
                     for J in 2 .. Natural (Mine.Length) loop
                        declare
                           Key : constant Place := Mine (J);
                           K   : Natural := J;
                        begin
                           while K > 1 and then Mine (K - 1).Key > Key.Key loop
                              Mine (K) := Mine (K - 1);
                              K := K - 1;
                           end loop;
                           Mine (K) := Key;
                        end;
                     end loop;
                  end if;
                  declare
                     Seen : Str_Sets.Set;
                     First : Boolean := True;
                  begin
                     for P of Mine loop
                        if not Seen.Contains (To_String (P.Label)) then
                           Seen.Insert (To_String (P.Label));
                           if not First then
                              Append (Text, ", ");
                           end if;
                           First := False;
                           Append (Text, P.Label);
                        end if;
                     end loop;
                  end;
                  if Length (Result) > 0 then
                     Append (Result, "; ");
                  end if;
                  Append (Result, Outline.Display (V, Short_Form => True) & (if Pages then ": " else " ") & To_String (Text));
               end if;
            end;
         end;
      end loop;
      return To_String (Result);
   end Join_Places;

   --  where an occurrence is, for the plain Markdown copy: its nearest section, else its chapter
   function Where (R : Resolver; O : Occurrence) return String is
   begin
      if Length (O.Section) > 0 and then R.O.By_Uuid.Contains (To_String (O.Section)) then
         return Outline.Display (R.O.Rows (R.O.By_Uuid.Element (To_String (O.Section))));
      elsif R.O.By_Uuid.Contains (To_String (O.Unit)) then
         return Outline.Display (R.O.Rows (R.O.By_Uuid.Element (To_String (O.Unit))));
      end if;
      return "";
   end Where;

   function Page_Number (S : String) return Natural is
   begin
      return Natural'Value (S);
   exception
      when Constraint_Error =>
         return 0;
   end Page_Number;

   procedure Add_Place (R : Resolver; Places : in out Place_Vectors.Vector; O : Occurrence) is
   begin
      if R.Pages = Plain_Pages then
         Places.Append (Place'(Volume => O.Volume, Label => To_Unbounded_String (Where (R, O)), Key => 0));
      else
         declare
            Pg : constant String := Page_Of (R, To_String (O.Id));
         begin
            Places.Append (Place'(Volume => O.Volume, Label => To_Unbounded_String (Pg), Key => Page_Number (Pg)));
         end;
      end if;
   end Add_Place;

   function Cite_Label (R : Resolver; Key : String) return String is
   begin
      if not R.Bib.Contains (Key) then
         raise Tokens_Error with "no bibliography entry for cite:" & Key & " (declare it once with [[bib:" & Key & " author=...; title=...]])";
      end if;
      declare
         E : constant Bib_Entry := R.Bib.Element (Key);
      begin
         if R.Cite_Numbered then
            return Dec (E.Number);
         end if;
         return (if Length (E.Author) > 0 then Author_Names (To_String (E.Author)) else To_String (E.Title))
           & " " & (if Length (E.Year) > 0 then To_String (E.Year) else "n.d.") & To_String (E.Suffix);
      end;
   end Cite_Label;

   function Resolve_Cite (R : Resolver; Id : String; Keys : String; Locator : String) return String is
      Labels : Unbounded_String;
      First  : Boolean := True;
   begin
      for K of Split_On (Keys, ',') loop
         if Length (K) > 0 then
            if not First then
               Append (Labels, (if R.Cite_Numbered then ", " else "; "));
            end if;
            First := False;
            Append (Labels, Cite_Label (R, To_String (K)));
         end if;
      end loop;
      if First then
         raise Tokens_Error with "cite: needs a key";
      end if;
      declare
         Loc  : constant String := (if Locator /= "" then ", p. " & Locator else "");
         Text : constant String :=
           (if R.Cite_Numbered then "[" & To_String (Labels) & Loc & "]" else "(" & To_String (Labels) & Loc & ")");
      begin
         return Text & (if R.Plain then "" else "<!--raw-typst #pgan(""" & Id & """)-->");
      end;
   end Resolve_Cite;

   -- the index

   type Entry_Info is record
      Display  : Unbounded_String;
      Level    : Positive := 1;
      Occs     : Occ_Vectors.Vector;
      See      : Unbounded_String;
      See_Also : Unbounded_String;
   end record;
   package Entry_Maps is new Ada.Containers.Indefinite_Ordered_Maps (String, Entry_Info);

   function Generate_Index (R : Resolver) return String is
      Entries : Entry_Maps.Map;
      Result  : Unbounded_String;
   begin
      for O of R.Occs loop
         if O.Kind = Occ_Index then
            declare
               Levels : constant Str_Vectors.Vector := Split_On (To_String (O.Text), '!');
               Path   : Unbounded_String;
               Depth  : Natural := 0;
            begin
               if Natural (Levels.Length) > 3 then
                  raise Tokens_Error with "ix:" & To_String (O.Text) & ": at most three levels (main!sub!subsub)";
               end if;
               for L of Levels loop
                  declare
                     S  : constant String := To_String (L);
                     At_Sign : constant Natural := Ada.Strings.Fixed.Index (S, "@");
                     Disp : constant String := (if At_Sign = 0 then S else Strip_WS (S (S'First .. At_Sign - 1)));
                     Key  : constant String := To_Low (if At_Sign = 0 then S else Strip_WS (S (At_Sign + 1 .. S'Last)));
                  begin
                     Depth := Depth + 1;
                     if Depth > 1 then
                        Append (Path, US);
                     end if;
                     Append (Path, Key);
                     if not Entries.Contains (To_String (Path)) then
                        Entries.Insert
                          (To_String (Path),
                           Entry_Info'(Display => To_Unbounded_String (Disp), Level => Depth, others => <>));
                     end if;
                  end;
               end loop;
               declare
                  E  : Entry_Info renames Entries (To_String (Path));
                  Fl : constant Str_Vectors.Vector := Split_On (To_String (O.Flags), '|');
               begin
                  for F of Fl loop
                     declare
                        S : constant String := To_String (F);
                     begin
                        if Starts (S, "seealso:") then
                           Append (E.See_Also, (if Length (E.See_Also) > 0 then "; " else "") & S (S'First + 8 .. S'Last));
                        elsif Starts (S, "see:") then
                           Append (E.See, (if Length (E.See) > 0 then "; " else "") & S (S'First + 4 .. S'Last));
                        end if;
                     end;
                  end loop;
                  if not (Ada.Strings.Fixed.Index (To_String (O.Flags), "|see") /= 0
                          and then Ada.Strings.Fixed.Index (To_String (O.Flags), "|start") = 0
                          and then Ada.Strings.Fixed.Index (To_String (O.Flags), "|end") = 0)
                  then
                     E.Occs.Append (O);
                  end if;
               end;
            end;
         end if;
      end loop;

      declare
         Letter : Character := ' ';
         Open   : Boolean := False;
      begin
         for Cur in Entries.Iterate loop
            declare
               Key : constant String := Entry_Maps.Key (Cur);
               E   : constant Entry_Info := Entry_Maps.Element (Cur);
               Places : Place_Vectors.Vector;
               Open_Start : Natural := 0;
               Open_Vol : Unbounded_String;
            begin
               if E.Level = 1 then
                  declare
                     C : constant Character := (if Key'Length > 0 then Key (Key'First) else '#');
                     L : constant Character :=
                       (if C in 'a' .. 'z' then Character'Val (Character'Pos (C) - 32)
                        elsif C in '0' .. '9' then '#' else '#');
                  begin
                     if L /= Letter then
                        if Open then
                           Append (Result, ASCII.LF);
                        end if;
                        Letter := L;
                        Open := True;
                        Append (Result, "**" & L & "**" & ASCII.LF & ASCII.LF);
                     end if;
                  end;
               end if;
               --  the places: pages, with start..end pairs as ranges; or sections
               for O of E.Occs loop
                  if R.Pages = Plain_Pages then
                     if Ada.Strings.Fixed.Index (To_String (O.Flags), "|end") = 0 then
                        Add_Place (R, Places, O);
                     end if;
                  else
                     declare
                        Pg : constant String := Page_Of (R, To_String (O.Id));
                        N  : constant Natural := Page_Number (Pg);
                     begin
                        if Ada.Strings.Fixed.Index (To_String (O.Flags), "|start") /= 0 then
                           Open_Start := N;
                           Open_Vol := O.Volume;
                        elsif Ada.Strings.Fixed.Index (To_String (O.Flags), "|end") /= 0 and then Open_Start > 0 then
                           Places.Append
                             (Place'(Volume => Open_Vol,
                                     Label => To_Unbounded_String
                                       (if Open_Start = N then Dec (N) else Dec (Open_Start) & En_Dash & Dec (N)),
                                     Key => Open_Start));
                           Open_Start := 0;
                        else
                           Places.Append (Place'(Volume => O.Volume, Label => To_Unbounded_String (Pg), Key => N));
                        end if;
                     end;
                  end if;
               end loop;
               if Open_Start > 0 then            --  a start with no end: the page alone
                  Places.Append (Place'(Volume => Open_Vol, Label => To_Unbounded_String (Dec (Open_Start)), Key => Open_Start));
               end if;
               declare
                  Refs : constant String := Join_Places (R, Places, R.Pages /= Plain_Pages);
               begin
                  Append (Result, String'(1 .. 2 * (E.Level - 1) => ' ') & "- " & To_String (E.Display));
                  if Refs /= "" then
                     Append (Result, ", " & Refs);
                  end if;
                  if Length (E.See) > 0 then
                     Append (Result, ", *see* " & To_String (E.See));
                  end if;
                  if Length (E.See_Also) > 0 then
                     Append (Result, (if Refs /= "" or else Length (E.See) > 0 then "; " else ", ") & "*see also* " & To_String (E.See_Also));
                  end if;
                  Append (Result, ASCII.LF);
               end;
            end;
         end loop;
      end;
      return To_String (Result);
   end Generate_Index;

   function Generate_Notes (R : Resolver; Scope : String) return String is
      Result : Unbounded_String;
      Last_Unit : Unbounded_String;
   begin
      for O of R.Occs loop
         if O.Kind = Occ_Note and then (Scope = "" or else To_String (O.Unit) = Scope or else To_String (O.Volume) = Scope) then
            if O.Unit /= Last_Unit then
               Last_Unit := O.Unit;
               if Length (Result) > 0 then
                  Append (Result, ASCII.LF);
               end if;
               declare
                  Row : Outline.Row renames R.O.Rows (R.O.By_Uuid.Element (To_String (O.Unit)));
                  Vol : Outline.Row renames R.O.Rows (R.O.By_Uuid.Element (To_String (O.Volume)));
                  Disp : constant String := Outline.Display (Row);
               begin
                  Append (Result, "**" & Outline.Display (Vol, Short_Form => True) & ", " & Disp
                          & (if To_String (Row.Title) /= "" and then Disp /= To_String (Row.Title)
                             then " " & Em_Dash & " " & To_String (Row.Title) else "") & "**" & ASCII.LF & ASCII.LF);
               end;
            end if;
            declare
               Where_Text : constant String :=
                 (if R.Pages = Plain_Pages then Where (R, O) else "p. " & Page_Of (R, To_String (O.Id)));
            begin
               Append (Result, Dec (O.Number) & ". " & To_String (O.Text)
                       & (if Where_Text /= "" then " (" & Where_Text & ")" else "") & ASCII.LF);
            end;
         end if;
      end loop;
      return To_String (Result);
   end Generate_Notes;

   package Place_Maps is new Ada.Containers.Indefinite_Ordered_Maps (String, Place_Vectors.Vector, "<", Place_Vectors."=");

   function Generate_References (R : Resolver; Cited_Only : Boolean) return String is
      Sorted : Str_Maps.Map;       -- number (zero padded) -> key
      Result : Unbounded_String;
      Cites  : Place_Maps.Map;     -- key -> the places it is cited at (one pass over the citations)
   begin
      for O of R.Occs loop
         if O.Kind = Occ_Cite then
            for K of Split_On (To_String (O.Text), ',') loop
               declare
                  Key : constant String := To_String (K);
               begin
                  if not Cites.Contains (Key) then
                     Cites.Insert (Key, Place_Vectors.Empty_Vector);
                  end if;
                  Add_Place (R, Cites.Reference (Key), O);
               end;
            end loop;
         end if;
      end loop;
      for Cur in R.Bib.Iterate loop
         declare
            E : constant Bib_Entry := Bib_Maps.Element (Cur);
            N : constant String := Dec (E.Number);
         begin
            Sorted.Include (String'(1 .. 9 - N'Length => '0') & N, To_String (E.Key));
         end;
      end loop;
      for Cur in Sorted.Iterate loop
         declare
            Key : constant String := Str_Maps.Element (Cur);
            E   : constant Bib_Entry := R.Bib.Element (Key);
            Places : constant Place_Vectors.Vector :=
              (if Cites.Contains (Key) then Cites.Element (Key) else Place_Vectors.Empty_Vector);
            Line : Unbounded_String;
         begin
            if not (Cited_Only and then Places.Is_Empty) then
               Append (Line, (if R.Cite_Numbered then Dec (E.Number) & ". " else "- "));
               if Length (E.Author) > 0 then
                  Append (Line, E.Author);
               end if;
               Append (Line, (if Length (E.Author) > 0 then " " else "") & "("
                       & (if Length (E.Year) > 0 then To_String (E.Year) else "n.d.") & To_String (E.Suffix) & "). *"
                       & To_String (E.Title) & "*.");
               if Length (E.Place) > 0 or else Length (E.Publisher) > 0 then
                  Append (Line, " " & To_String (E.Place) & (if Length (E.Place) > 0 and then Length (E.Publisher) > 0 then ": " else "")
                          & To_String (E.Publisher) & ".");
               end if;
               if Length (E.Address) > 0 then
                  Append (Line, " " & To_String (E.Address));
               end if;
               if Length (E.Note) > 0 then
                  Append (Line, " " & To_String (E.Note));
               end if;
               if not Places.Is_Empty then
                  Append (Line, " *Cited on* " & Join_Places (R, Places, R.Pages /= Plain_Pages) & ".");
               end if;
               Append (Result, Line);
               Append (Result, ASCII.LF);
            end if;
         end;
      end loop;
      return To_String (Result);
   end Generate_References;

   -- ── Resolve ──────────────────────────────────────────────────────────────

   function Kind_Of (Prefix : String) return Outline.Kind is
   begin
      if Prefix = "c" then return Outline.Chapter;
      elsif Prefix = "p" then return Outline.Part;
      elsif Prefix = "a" then
         raise Tokens_Error with "the a: token is gone: an appendix is a chapter, write [[c:id]]";
      elsif Prefix = "d" then return Outline.Division;
      elsif Prefix = "n" then return Outline.Front_Matter;
      elsif Prefix = "u" then return Outline.Unlisted;
      elsif Prefix = "s" then return Outline.Section;
      elsif Prefix = "v" then return Outline.Volume;
      elsif Prefix = "f" then return Outline.Figure;
      else raise Tokens_Error with "Unknown token prefix: " & Prefix;
      end if;
   end Kind_Of;

   function Resolve (R : Resolver; Token_Body : String) return String is
      B : constant String := Strip_WS (Token_Body);

      function Split_First (S : String; Sep : Character)
        return Str_Vectors.Vector is
         V     : Str_Vectors.Vector;
         Start : Natural := S'First;
         I     : Natural;
      begin
         loop
            I := Ada.Strings.Fixed.Index (S (Start .. S'Last), String'(1 => Sep));
            if I = 0 then
               V.Append (To_Unbounded_String (S (Start .. S'Last)));
               exit;
            end if;
            V.Append (To_Unbounded_String (S (Start .. I - 1)));
            Start := I + 1;
         end loop;
         return V;
      end Split_First;

      Parts  : Str_Vectors.Vector;
      Flags  : Str_Vectors.Vector;
      Prefix : Unbounded_String;
      Uuid   : Unbounded_String;
      Vol_Id : Unbounded_String;     -- the volume named in a three-part token [[c:id00900:id00042]]
      Colon  : Natural;

      --  the page of an id: a Typst lookup in the same volume, the number from a page map for another volume
      --  (and for the plain Markdown copy, which has no Typst)
      function Page_Text (Ident : String; Foreign : Boolean) return String is
      begin
         if Foreign then
            Foreign_Refs := Foreign_Refs + 1;
         end if;
         if R.Pages = Plain_Pages or else Foreign then
            if R.Page_Map.Contains (Ident) then
               return R.Page_Map.Element (Ident);
            elsif R.Pages = Plain_Pages then
               raise Tokens_Error with
                 "page ref " & Ident & ": no page number is known (build the PDF first, so that the page map exists)";
            else
               Pending_Warning := To_Unbounded_String
                 ("the page of " & Ident & " in another volume is not known yet; written as ? "
                  & "(build that volume's PDF, then this volume again)");
               return "?";
            end if;
         end if;
         return "<!--raw-typst #pageof(""" & Ident & """)-->";
      end Page_Text;

      --  True when the outline has volumes and the id is in another volume than the one being rendered
      function Is_Foreign (Ident : String) return Boolean is
      begin
         if not R.O.Has_Volumes then
            return False;
         elsif R.O.By_Uuid.Contains (Ident) then
            return R.O.Rows (R.O.By_Uuid.Element (Ident)).Volume /= R.Current_Vol;
         elsif R.Anchor_Vol.Contains (Ident) then
            return R.Anchor_Vol.Element (Ident) /= To_String (R.Current_Vol);
         end if;
         return False;
      end Is_Foreign;
   begin
      --  the tokens of a set: index markers, notes, citations, the bibliography and the places they are printed
      if Starts (B, "ix:") or else Starts (B, "fn:") or else Starts (B, "cite:") or else Starts (B, "bib:")
        or else B = "index" or else B = "notes" or else Starts (B, "notes:")
        or else B = "references" or else Starts (B, "references|")
      then
         if not R.O.Has_Volumes then
            raise Tokens_Error with
              "index, notes, citations and references need a set of volumes (a v: row in the outline; a one-volume set will do)";
         end if;
         declare
            Vol : constant String := To_String (R.Current_Vol);
            Id_Of : constant String :=
              (if Starts (B, "ix:") then Occ_Id ("ix", Vol, To_String (Cur_File), Cur_Line, Cur_Col)
               elsif Starts (B, "fn:") then Occ_Id ("fn", Vol, To_String (Cur_File), Cur_Line, Cur_Col)
               elsif Starts (B, "cite:") then Occ_Id ("ct", Vol, To_String (Cur_File), Cur_Line, Cur_Col)
               else "");
         begin
            if Starts (B, "ix:") then
               if not R.Occ_By_Id.Contains (Id_Of) then
                  raise Tokens_Error with "index marker at a place the pre-scan did not see";
               end if;
               return (if R.Plain then "" else "<!--raw-typst #pgan(""" & Id_Of & """)-->");
            elsif Starts (B, "fn:") then
               if not R.Occ_By_Id.Contains (Id_Of) then
                  raise Tokens_Error with "footnote at a place the pre-scan did not see";
               end if;
               declare
                  N : constant Natural := R.Occs (R.Occ_By_Id.Element (Id_Of)).Number;
               begin
                  return (if R.Plain then "<sup>" & Dec (N) & "</sup>"
                          else "<!--raw-typst #pgan(""" & Id_Of & """)#super[" & Dec (N) & "]-->");
               end;
            elsif Starts (B, "cite:") then
               declare
                  Parts : constant Str_Vectors.Vector := Split_On (After_Colon (B, "cite:"), '|');
                  Loc   : Unbounded_String;
               begin
                  for K in 2 .. Natural (Parts.Length) loop
                     declare
                        F : constant String := To_String (Parts (K));
                     begin
                        if Starts (F, "p:") then
                           Loc := To_Unbounded_String (Strip_WS (F (F'First + 2 .. F'Last)));
                        else
                           raise Tokens_Error with "cite: unknown flag '" & F & "' (p:PAGE)";
                        end if;
                     end;
                  end loop;
                  return Resolve_Cite (R, Id_Of, To_String (Parts (1)), To_String (Loc));
               end;
            elsif Starts (B, "bib:") then
               return "";
            elsif B = "index" then
               return Generate_Index (R);
            elsif B = "notes" then
               return Generate_Notes (R, "");
            elsif Starts (B, "notes:") then
               return Generate_Notes (R, After_Colon (B, "notes:"));
            else
               return Generate_References (R, B = "references|cited");
            end if;
         end;
      end if;

      if B = "toc" then
         return Generate_Toc (R);
      elsif B = "toc:all" then
         return Generate_Toc (R, All_Volumes => True);
      end if;

      if B'Length >= 7 and then B (B'First .. B'First + 6) = "anchor:" then
         declare
            Aid : constant String := Key_Of (R, Strip_WS (B (B'First + 7 .. B'Last)));
         begin
            if not R.Anchor_Ids.Contains (Aid) then
               raise Tokens_Error with
                 "anchor id " & Aid & " was not registered (pre-scan missed it?)";
            end if;
            if R.Plain then
               return "";
            end if;
            return "<!--raw-typst #pgan(""" & Aid & """)-->";
         end;
      end if;

      if B'Length >= 5 and then B (B'First .. B'First + 4) = "page:" then
         declare
            Ident : constant String := Key_Of (R, Strip_WS (B (B'First + 5 .. B'Last)));
         begin
            if not R.Anchor_Ids.Contains (Ident)
              and then not R.O.By_Uuid.Contains (Ident)
            then
               raise Tokens_Error with
                 "page ref " & Ident & ": no such anchor or outline entry";
            end if;
            return Page_Text (Ident, Is_Foreign (Ident));
         end;
      end if;

      Parts := Split_First (B, '|');
      declare
         Head_Str : constant String := Strip_WS (To_String (Parts (1)));
      begin
         for J in 2 .. Natural (Parts.Length) loop
            Flags.Append (To_Unbounded_String (Strip_WS (To_String (Parts (J)))));
         end loop;

         Colon := Ada.Strings.Fixed.Index (Head_Str, ":");
         if Colon = 0 then
            raise Tokens_Error with "Invalid token (no colon): " & B;
         end if;
         Prefix := To_Unbounded_String (Strip_WS (Head_Str (Head_Str'First .. Colon - 1)));
         Uuid   := To_Unbounded_String (Strip_WS (Head_Str (Colon + 1 .. Head_Str'Last)));
         --  [[c:id00900:id00042]]: the volume, then the entry; the volume is checked and always shown
         Colon := Ada.Strings.Fixed.Index (To_String (Uuid), ":");
         if Colon /= 0 then
            declare
               U : constant String := To_String (Uuid);
            begin
               Vol_Id := To_Unbounded_String (Strip_WS (U (U'First .. Colon - 1)));
               Uuid   := To_Unbounded_String (Strip_WS (U (Colon + 1 .. U'Last)));
            end;
         end if;
      end;

      if To_String (Prefix) = "cc" then
         return Resolve_Chapter_List (R, To_String (Uuid), Has_Flag (Flags, "sort"));
      end if;
      Uuid := To_Unbounded_String (Key_Of (R, To_String (Uuid)));
      Vol_Id := To_Unbounded_String (Key_Of (R, To_String (Vol_Id)));

      declare
         Kid : constant Outline.Kind := Kind_Of (To_String (Prefix));
      begin
         if not R.O.By_Uuid.Contains (To_String (Uuid)) then
            if R.O.Excluded.Contains (To_String (Uuid)) then
               raise Tokens_Error with
                 To_String (Prefix) & ":" & To_String (Uuid) & " is left out of the book (its outline row begins with #)";
            end if;
            raise Tokens_Error with
              "UUID not in outline: " & To_String (Prefix) & ":" & To_String (Uuid);
         end if;
         declare
            E : Outline.Row renames R.O.Rows (R.O.By_Uuid.Element (To_String (Uuid)));
         begin
            if E.K /= Kid then
               raise Tokens_Error with
                 "Token prefix '" & To_String (Prefix) & "' expects a " &
                 Kid'Image & ", but UUID " & To_String (Uuid) & " is a " & E.K'Image;
            end if;
            if Length (Vol_Id) > 0 then
               if not R.O.By_Uuid.Contains (To_String (Vol_Id))
                 or else R.O.Rows (R.O.By_Uuid.Element (To_String (Vol_Id))).K /= Outline.Volume
               then
                  raise Tokens_Error with "not a volume: " & To_String (Vol_Id);
               elsif E.K /= Outline.Volume and then E.Volume /= Vol_Id then
                  raise Tokens_Error with
                    To_String (Uuid) & " is not in volume " & To_String (Vol_Id) & " but in volume " & To_String (E.Volume);
               end if;
            end if;
            if Has_Flag (Flags, "hide") then
               return "";            --  the entry stands here; nothing is written
            end if;
            if Has_Flag (Flags, "page") then
               return Page_Text (To_String (Uuid), Is_Foreign (To_String (Uuid)));
            end if;
            if Has_Flag (Flags, "title") and then Length (E.Title) = 0 then
               raise Tokens_Error with
                 To_String (Prefix) & ":" & To_String (Uuid) & "|title: the entry has no title";
            end if;
            declare
               --  |title: the entry by its title alone
               Shown : constant String :=
                 (if Has_Flag (Flags, "title") then To_String (E.Title)
                  else Outline.Display
                    (E, Has_Flag (Flags, "n"), Has_Flag (Flags, "s"), Has_Flag (Flags, "p"),
                     Own => Has_Flag (Flags, "own")));
               --  an entry of another volume is written with its volume ("Volume 1, Chapter 3"); |v asks for it in the
               --  same volume too, |local never writes it; the number-only forms (|n, |p) are fragments and never do
               Qualify : constant Boolean :=
                 R.O.Has_Volumes and then E.K /= Outline.Volume and then not Has_Flag (Flags, "local")
                 and then not Has_Flag (Flags, "n") and then not Has_Flag (Flags, "p")
                 and then not Has_Flag (Flags, "title")
                 and then (Has_Flag (Flags, "v") or else Length (Vol_Id) > 0 or else E.Volume /= R.Current_Vol);
               --  The page of a reference.  pg: "Chapter 8 (page 70)"; pgi, inside parentheses already: "Chapter 8, page 70";
               --  cf: "(cf. Chapter 8, page 70)"; cfi, inside parentheses: "cf. Chapter 8, page 70".  The lead word is the
               --  cf of the build block ("see also" will do), the word before the number its page-word.  The plain
               --  Markdown copy has no pages: with no page map it keeps the bare reference.
               Paged : constant Boolean :=
                 (Has_Flag (Flags, "pg") or else Has_Flag (Flags, "pgi") or else Has_Flag (Flags, "cf")
                  or else Has_Flag (Flags, "cfi"))
                 and then not Has_Flag (Flags, "n") and then not Has_Flag (Flags, "p")
                 and then not (R.Pages = Plain_Pages and then not R.Page_Map.Contains (To_String (Uuid)));
               Core : constant String :=
                 (if Qualify
                  then Outline.Display (R.O.Rows (R.O.By_Uuid.Element (To_String (E.Volume)))) & ", " & Shown
                  else Shown);
               Page_Str : constant String :=
                 (if Paged then To_String (R.Page_Word) & " " & Page_Text (To_String (Uuid), Is_Foreign (To_String (Uuid)))
                  else "");
            begin
               if not Paged then
                  return Core;
               elsif Has_Flag (Flags, "pg") then
                  return Core & " (" & Page_Str & ")";
               elsif Has_Flag (Flags, "pgi") then
                  return Core & ", " & Page_Str;
               elsif Has_Flag (Flags, "cf") then
                  return "(" & To_String (R.Cf_Label) & " " & Core & ", " & Page_Str & ")";
               end if;
               return To_String (R.Cf_Label) & " " & Core & ", " & Page_Str;
            end;
         end;
      end;
   end Resolve;

end Tokens;
