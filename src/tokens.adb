--  tokens.adb — the {{token}} resolver and TOC generator, a faithful port of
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
      Disp  : constant String :=
        (if E.K in Outline.Division | Outline.Front_Matter | Outline.Unlisted then ""
         else Outline.Display (E));
      Title : constant String :=
        (if E.Suppress_Title then "" else To_String (E.Title));
   begin
      if Disp /= "" and then Title /= "" and then Disp /= Title then
         return Disp & " " & Em_Dash & " " & Title;
      end if;
      if Disp /= "" then
         return Disp;
      else
         return Title;
      end if;
   end Toc_Text;

   function Generate_Toc (R : Resolver; All_Volumes : Boolean := False) return String is
      Lines : Str_Vectors.Vector;
   begin
      for I in 1 .. Natural (R.O.Rows.Length) loop
         declare
            E : Outline.Row renames R.O.Rows (I);
         begin
            if R.O.Has_Volumes and then not All_Volumes and then E.Volume /= R.Current_Vol then
               null;      --  the contents of a volume list that volume only; {{toc:all}} lists them all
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
            U : constant String := Strip_WS (Part);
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
                       (Outline.Format_Number (Recs (J).Style, Recs (J).N)));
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

   -- ── Resolve ──────────────────────────────────────────────────────────────

   function Kind_Of (Prefix : String) return Outline.Kind is
   begin
      if Prefix = "c" then return Outline.Chapter;
      elsif Prefix = "p" then return Outline.Part;
      elsif Prefix = "a" then
         raise Tokens_Error with "the a: token is gone: an appendix is a chapter, write {{c:id}}";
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
      Vol_Id : Unbounded_String;     -- the volume named in a three-part token {{c:id00900:id00042}}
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
      if B = "toc" then
         return Generate_Toc (R);
      elsif B = "toc:all" then
         return Generate_Toc (R, All_Volumes => True);
      end if;

      if B'Length >= 7 and then B (B'First .. B'First + 6) = "anchor:" then
         declare
            Aid : constant String := Strip_WS (B (B'First + 7 .. B'Last));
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
            Ident : constant String := Strip_WS (B (B'First + 5 .. B'Last));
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
         --  {{c:id00900:id00042}}: the volume, then the entry; the volume is checked and always shown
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

      declare
         Kid : constant Outline.Kind := Kind_Of (To_String (Prefix));
      begin
         if not R.O.By_Uuid.Contains (To_String (Uuid)) then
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
            if Has_Flag (Flags, "page") then
               return Page_Text (To_String (Uuid), Is_Foreign (To_String (Uuid)));
            end if;
            declare
               Shown : constant String := Outline.Display
                 (E, Has_Flag (Flags, "n"), Has_Flag (Flags, "s"), Has_Flag (Flags, "p"));
               --  an entry of another volume is written with its volume ("Volume 1, Chapter 3"); |v asks for it in the
               --  same volume too, |local never writes it; the number-only forms (|n, |p) are fragments and never do
               Qualify : constant Boolean :=
                 R.O.Has_Volumes and then E.K /= Outline.Volume and then not Has_Flag (Flags, "local")
                 and then not Has_Flag (Flags, "n") and then not Has_Flag (Flags, "p")
                 and then (Has_Flag (Flags, "v") or else Length (Vol_Id) > 0 or else E.Volume /= R.Current_Vol);
            begin
               if Qualify then
                  return Outline.Display (R.O.Rows (R.O.By_Uuid.Element (To_String (E.Volume)))) & ", " & Shown;
               end if;
               return Shown;
            end;
         end;
      end;
   end Resolve;

end Tokens;
