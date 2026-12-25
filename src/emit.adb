--  emit.adb — the writers, byte-identical to render.py.

with Ada.Containers.Indefinite_Ordered_Sets;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with Files;

package body Emit is

   use Ada.Strings.Unbounded;

   use type Outline.Kind;

   --  UTF-8 for U+2014 EM DASH (the marker's "— DO NOT EDIT").
   Em_Dash : constant String :=
     Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#94#);

   -- ── CSV (Python csv.writer, excel dialect, QUOTE_MINIMAL) ────────────────

   function Needs_Quote (S : String) return Boolean is
   begin
      for I in S'Range loop
         if S (I) = ',' or else S (I) = '"'
           or else S (I) = ASCII.LF or else S (I) = ASCII.CR
         then
            return True;
         end if;
      end loop;
      return False;
   end Needs_Quote;

   function Csv_Field (S : String) return String is
      B : Unbounded_String;
   begin
      if Needs_Quote (S) then
         Append (B, '"');
         for I in S'Range loop
            if S (I) = '"' then
               Append (B, '"');
            end if;
            Append (B, S (I));
         end loop;
         Append (B, '"');
         return To_String (B);
      else
         return S;
      end if;
   end Csv_Field;

   function Dec (N : Natural) return String is
   begin
      return Ada.Strings.Fixed.Trim (Natural'Image (N), Ada.Strings.Left);
   end Dec;

   function Kind_Name (K : Outline.Kind) return String is
   begin
      case K is
         when Outline.Chapter   => return "chapter";
         when Outline.Part      => return "part";
         when Outline.Division  => return "division";
         when Outline.Front_Matter => return "front-matter";
         when Outline.Unlisted  => return "unlisted";
         when Outline.Section   => return "section";
         when Outline.Volume    => return "volume";
         when Outline.Figure    => return "figure";
      end case;
   end Kind_Name;

   function Style_Name (E : Outline.Row) return String is
   begin
      if E.K in Outline.Division | Outline.Front_Matter | Outline.Unlisted then
         return "";
      end if;
      case E.Style is
         when Outline.Arabic      => return "arabic";
         when Outline.Roman       => return "roman";
         when Outline.Roman_Lower => return "roman-lower";
         when Outline.Letter      => return "letter";
         when Outline.Letter_Lower => return "letter-lower";
         when Outline.No_Number   => return "none";
      end case;
   end Style_Name;

   -- ── number_map.csv ───────────────────────────────────────────────────────

   procedure Write_Number_Map (O : Outline.Outline_Type; Path : String; Volume : String := "") is
      Buf : Unbounded_String;
      --  the text declares entries: a slug column, by which a program can find the number of a name
      Declared : constant Boolean := (for some E of O.Rows => E.Named or else (E.K in Outline.Section | Outline.Figure and then Length (E.Slug) > 0));

      procedure Emit (S : String) is
      begin
         Append (Buf, S);
      end Emit;
   begin
      --  a depth column is added at the end only when an outline has nested sections, so that the number
      --  map of every other book stays byte for byte as it was
      Emit ("uuid,kind,title,label,short,style,n,rendered,parent" & (if O.Nested then ",depth" else "")
            & (if O.Has_Volumes then ",volume" else "") & (if Declared then ",slug" else "") & ASCII.CR & ASCII.LF);

      for I in 1 .. Natural (O.Rows.Length) loop
         declare
            E : Outline.Row renames O.Rows (I);
            Uuid_Key : constant String := To_String (E.Uuid);
         begin
            if Volume /= "" and then To_String (E.Volume) /= Volume then
               goto Skip;
            end if;
            Emit (Csv_Field (Uuid_Key) & ",");
            Emit (Csv_Field (Kind_Name (E.K)) & ",");
            Emit (Csv_Field (To_String (E.Title)) & ",");
            Emit (Csv_Field (To_String (E.Label)) & ",");
            Emit (Csv_Field (To_String (E.Short)) & ",");
            Emit (Csv_Field (Style_Name (E)) & ",");
            Emit (Csv_Field ((if E.Has_N then Dec (E.N) else "")) & ",");
            Emit (Csv_Field (Outline.Display (E)) & ",");
            Emit (Csv_Field (To_String (E.Parent)));
            if O.Nested then
               Emit ("," & Csv_Field ((if E.K = Outline.Section then Dec (E.Depth) else "")));
            end if;
            if O.Has_Volumes then
               Emit ("," & Csv_Field (To_String (E.Volume)));
            end if;
            if Declared then
               Emit ("," & Csv_Field (To_String (E.Slug)));
            end if;
            Emit (ASCII.CR & ASCII.LF);
            <<Skip>>
            null;
         end;
      end loop;

      Files.Write (Path, To_String (Buf));
   end Write_Number_Map;

   -- ── book.typ ─────────────────────────────────────────────────────────────

   function Basename (Fname : String) return String is
      Idx : Natural := 0;
   begin
      for I in Fname'Range loop
         if Fname (I) = '/' then
            Idx := I;
         end if;
      end loop;
      if Idx = 0 then
         return Fname;
      end if;
      return Fname (Idx + 1 .. Fname'Last);
   end Basename;

   function Make_Chapter_Call (Fname : String; E : Outline.Row) return String is
      Base : constant String := Basename (Fname);
      Args : Unbounded_String;
   begin
      Append (Args, '"' & Base & '"');
      Append (Args, ", token: """ & To_String (E.Token) & """");
      if E.K in Outline.Part | Outline.Front_Matter | Outline.Volume then
         Append (Args, ", part: true");
      end if;
      if not E.Toc then
         Append (Args, ", toc: false");
      end if;
      return "#chapter(" & To_String (Args) & ")";
   end Make_Chapter_Call;

   procedure Write_Book_Typ
     (O : Outline.Outline_Type; File_Map : File_Maps.Map;
      Template_Path : String; Out_Path : String;
      Volume : String := ""; Page_Ids : Id_Vectors.Vector := Id_Vectors.Empty_Vector;
      Half_Title : String := "") is

      package Str_Sets is new Ada.Containers.Indefinite_Ordered_Sets (String);

      Header_Raw : constant String := Files.Read (Template_Path);
      Ht_Pos     : constant Natural := Ada.Strings.Fixed.Index (Header_Raw, "// [[HALF-TITLE]]");
      --  the half-title of a volume goes where the template has the marker, else before the first chapter
      Header     : constant String :=
        (if Half_Title /= "" and then Ht_Pos > 0
         then Header_Raw (Header_Raw'First .. Ht_Pos - 1) & Half_Title & ASCII.LF
              & Header_Raw (Ht_Pos + 18 .. Header_Raw'Last)
         else Header_Raw);
      Fm_Lines   : Unbounded_String;
      Body_Lines : Unbounded_String;
      Seen       : Str_Sets.Set;
      Fm_First   : Boolean := True;
      Body_First : Boolean := True;

      procedure Append_Line
        (Buf : in out Unbounded_String; First : in out Boolean; S : String) is
      begin
         if not First then
            Append (Buf, ASCII.LF);
         end if;
         First := False;
         Append (Buf, S);
      end Append_Line;

      --  Front-matter entries (n:) are emitted at this marker in the template,
      --  before the body-page switch.  Templates without front matter simply
      --  omit the marker, and front-matter calls (if any) fall through before
      --  the body calls.
      Fm_Marker : constant String := "// [[FRONT-MATTER]]";
   begin
      for I in 1 .. Natural (O.Rows.Length) loop
         declare
            E : Outline.Row renames O.Rows (I);
         begin
            if E.K in Outline.Section | Outline.Figure then
               null;
            elsif Volume /= "" and then To_String (E.Volume) /= Volume then
               null;
            elsif not File_Map.Contains (To_String (E.Token)) then
               null;
            elsif Seen.Contains (File_Map.Element (To_String (E.Token))) then
               null;
            else
               Seen.Insert (File_Map.Element (To_String (E.Token)));
               declare
                  Call : constant String :=
                    Make_Chapter_Call (File_Map.Element (To_String (E.Token)), E);
               begin
                  if E.K = Outline.Front_Matter then
                     Append_Line (Fm_Lines, Fm_First, Call);
                  else
                     Append_Line (Body_Lines, Body_First, Call);
                  end if;
               end;
            end if;
         end;
      end loop;

      declare
         Auto_Marker : constant String :=
           "// Auto-generated by render.py from outline.txt " &
           Em_Dash & " DO NOT EDIT";
         Pos      : constant Natural :=
           Ada.Strings.Fixed.Index (Header, Fm_Marker);
         Fm_Block : constant String :=
           (if To_String (Fm_Lines) = "" then ""
            else To_String (Fm_Lines) & ASCII.LF);
         Result : Unbounded_String;
      begin
         if Pos > 0 then
            Append (Result, Header (Header'First .. Pos - 1));
            Append (Result, Fm_Block);
            Append (Result, Header (Pos + Fm_Marker'Length + 1 .. Header'Last));
         else
            Append (Result, Header);
            if To_String (Fm_Lines) /= "" then
               Append (Result, ASCII.LF);
               Append (Result, Fm_Lines);
            end if;
         end if;

         Append (Result, ASCII.LF & Auto_Marker & ASCII.LF & ASCII.LF);
         if Half_Title /= "" and then Ht_Pos = 0 then
            Append (Result, Half_Title & ASCII.LF);
         end if;
         Append (Result, Body_Lines);
         Append (Result, ASCII.LF);
         if not Page_Ids.Is_Empty then
            --  the page of every id, for the page maps of the set: `typst query book.typ "<buildabook-pagemap>"`
            Append (Result, ASCII.LF & "// buildabook: the page of every anchor of this volume (read back by `typst query` for the page maps)" & ASCII.LF);
            Append (Result, "#context [#metadata((");
            for I in 1 .. Natural (Page_Ids.Length) loop
               Append (Result, """" & Page_Ids (I) & """,");
            end loop;
            Append (Result, ").map(id => (id, { let hits = query(label(""pg-"" + id)); "
                            & "if hits.len() > 0 { str(counter(page).at(hits.first().location()).first()) } else { """" } }))) <buildabook-pagemap>]" & ASCII.LF);
         end if;
         Files.Write (Out_Path, To_String (Result));
      end;
   end Write_Book_Typ;

end Emit;
