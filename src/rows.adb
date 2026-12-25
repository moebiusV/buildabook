--  rows.adb -- see rows.ads.

with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Containers.Indefinite_Ordered_Sets;
with Ada.Containers.Indefinite_Vectors;
with Ada.Containers.Vectors;
with Ada.Directories;
with Ada.Exceptions;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Ada.Text_IO;

with GNAT.OS_Lib;

with Files;
with Materialize;
with Outline;

package body Rows is

   use Ada.Strings.Unbounded;
   use Ada.Text_IO;
   use type Outline.Kind;
   use type Materialize.Place_Kind;

   package Lines is new Ada.Containers.Indefinite_Vectors (Positive, String);
   package Text_Maps is new Ada.Containers.Indefinite_Ordered_Maps (String, String);
   package Line_Maps is new Ada.Containers.Indefinite_Ordered_Maps (Natural, String);
   package Sets is new Ada.Containers.Indefinite_Ordered_Sets (String);

   function Image (N : Natural) return String is
     (Ada.Strings.Fixed.Trim (Natural'Image (N), Ada.Strings.Both));

   function Trimmed (S : String) return String is
     (Ada.Strings.Fixed.Trim (S, Ada.Strings.Both));

   --  the lines of a text, each with what ends it, so that joining them gives the text back byte for byte
   function Split (Text : String) return Lines.Vector is
      R     : Lines.Vector;
      First : Natural := Text'First;
   begin
      for I in Text'Range loop
         if Text (I) = ASCII.LF then
            R.Append (Text (First .. I));
            First := I + 1;
         end if;
      end loop;
      if First <= Text'Last then
         R.Append (Text (First .. Text'Last) & ASCII.LF);
      end if;
      return R;
   end Split;

   procedure Replace_File (Path, Content : String) is
      Tmp  : constant String := Path & ".titles-new";
      Done : Boolean;
   begin
      Files.Write_Text (Tmp, To_Unbounded_String (Content));
      GNAT.OS_Lib.Rename_File (Tmp, Path, Done);
      if not Done then
         raise Program_Error with "cannot replace " & Path;
      end if;
   end Replace_File;

   function Dir_Of (Q : Build.Request; Volume : String) return String is
   begin
      for V of Q.Volumes loop
         if To_String (V.Uuid) = Volume and then Length (V.Src_Dir) > 0 then
            return To_String (V.Src_Dir);
         end if;
      end loop;
      return To_String (Q.Src_Dir);
   end Dir_Of;

   function Join_Path (Dir, Name : String) return String is
     (if Name'Length > 0 and then Name (Name'First) = '/' then Name else Dir & "/" & Name);

   --  the Markdown files of the book, in outline order of their first unit
   function Book_Files (Q : Build.Request) return Lines.Vector is
      R : Lines.Vector;
   begin
      for D of Build.Documents (To_String (Q.Outline_Path), To_String (Q.Src_Dir), To_String (Q.Filemap_Path)) loop
         declare
            Name : constant String := To_String (D.File);
            Path : constant String := Join_Path (Dir_Of (Q, To_String (D.Row.Volume)), Name);
         begin
            if Ada.Directories.Exists (Path)
              and then not (Name'Length > 4 and then Name (Name'Last - 3 .. Name'Last) = ".typ")
            then
               R.Append (Path);
            end if;
         end;
      end loop;
      return R;
   end Book_Files;

   function Items_In (Q : Build.Request; Path : String) return Materialize.Item_Vectors.Vector is
   begin
      return Materialize.Items_Of
        (Materialize.Without_Excluded
           (Files.Read (Path), Build.Parse_Outline (To_String (Q.Outline_Path)), Q.Opts.Literal_Code),
         Q.Opts.Literal_Code);
   exception
      when E : Materialize.Text_Error =>
         raise Build.Build_Error with Path & ": " & Ada.Exceptions.Exception_Message (E);
   end Items_In;

   --  what follows the token on a heading line: the entry's title ("" on a paragraph or an image)
   function Title_On (Line : String; Level : Natural) return String is
      Close : constant Natural := Ada.Strings.Fixed.Index (Line, "]]");
      Last  : Natural := Line'Last;
   begin
      if Level = 0 or else Close = 0 then
         return "";
      end if;
      while Last > Close + 1 and then Line (Last) in ASCII.LF | ASCII.CR | ' ' | ASCII.HT | '#' loop
         Last := Last - 1;
      end loop;
      return Trimmed (Line (Close + 2 .. Last));
   end Title_On;

   function Is_Unit_Head (C : Character) return Boolean is (C in 'c' | 'p' | 'a' | 'd' | 'n' | 'u');

   function Word (C : Character) return String is
     (case C is
         when 'c' => "chap", when 'p' => "part", when 's' => "sec", when 'f' => "fig", when 'd' => "div",
         when 'n' => "front", when 'u' => "unlisted", when others => (1 => C));

   All_Rows_Yes : Boolean := False;    -- "a" was answered: every further row of this run is added

   --  y, n, or a for all the rest; the end of the input is n
   function Ask (Question : String; All_Yes : in out Boolean) return Boolean is
   begin
      if All_Yes then
         return True;
      end if;
      loop
         Put (Question & " [y]es, [n]o, [a]ll: ");
         Flush;
         exit when End_Of_File;
         declare
            A : constant String := Trimmed (Get_Line);
         begin
            if A = "y" or else A = "n" or else A = "a" then
               New_Line;
               All_Yes := A = "a";
               return A /= "n";
            end if;
         end;
      end loop;
      New_Line;
      return False;
   end Ask;

   --  Text with what After holds for a line number written after that line (0: before the first)
   function Inserted (Text : String; After : Line_Maps.Map; Changed : Line_Maps.Map) return String is
      L : constant Lines.Vector := Split (Text);
      R : Unbounded_String;
   begin
      if After.Contains (0) then
         Append (R, After.Element (0));
      end if;
      for I in 1 .. Natural (L.Length) loop
         Append (R, (if Changed.Contains (I) then Changed.Element (I) else L (I)));
         if After.Contains (I) then
            Append (R, After.Element (I));
         end if;
      end loop;
      return To_String (R);
   end Inserted;

   procedure Add_To (M : in out Line_Maps.Map; Key : Natural; Text : String) is
   begin
      if M.Contains (Key) then
         M.Replace (Key, M.Element (Key) & Text);
      else
         M.Insert (Key, Text);
      end if;
   end Add_To;

   -- ── units ────────────────────────────────────────────────────────────────

   procedure Add_Units (Q : Build.Request; Dry_Run : Boolean; Added, Left : in out Natural) is
      Outline_Path : constant String := To_String (Q.Outline_Path);
      O            : constant Outline.Outline_Type := Build.Parse_Outline (Outline_Path);
      Filemap_Add  : Unbounded_String;
      After        : Line_Maps.Map;
      None         : Line_Maps.Map;

      package Name_Sorting is new Lines.Generic_Sorting;

      procedure One_Directory (Dir : String; Volume : String) is
         Names : Lines.Vector;
         Prev  : Natural := 0;       -- the outline line the block of the file before ends at
         Head  : Natural := 0;       -- the line before the first unit of the volume
      begin
         if not Ada.Directories.Exists (Dir) then
            return;
         end if;
         declare
            Search : Ada.Directories.Search_Type;
            Ent    : Ada.Directories.Directory_Entry_Type;
         begin
            Ada.Directories.Start_Search (Search, Dir, "*.md");
            while Ada.Directories.More_Entries (Search) loop
               Ada.Directories.Get_Next_Entry (Search, Ent);
               Names.Append (Ada.Directories.Simple_Name (Ent));
            end loop;
            Ada.Directories.End_Search (Search);
         end;
         Name_Sorting.Sort (Names);
         for E of O.Rows loop
            if E.K not in Outline.Section | Outline.Figure | Outline.Volume
              and then To_String (E.Volume) = Volume and then E.Line > 0
              and then (Head = 0 or else E.Line - 1 < Head)
            then
               Head := E.Line - 1;
            end if;
         end loop;
         for Name of Names loop
            declare
               Path  : constant String := Dir & "/" & Name;
               Text  : constant Lines.Vector := Split (Files.Read (Path));
               Ends  : Natural := 0;
            begin
               for It of Items_In (Q, Path) loop
                  if It.Level = 1 and then Is_Unit_Head (It.Head) then
                     declare
                        Id : constant String := To_String (It.Id);
                     begin
                        if O.By_Uuid.Contains (Id) then
                           declare
                              Unit : constant Outline.Row := O.Rows (O.By_Uuid.Element (Id));
                           begin
                              for E of O.Rows loop
                                 if (E.Uuid = Unit.Uuid or else E.Parent = Unit.Uuid) and then E.Line > Ends then
                                    Ends := E.Line;
                                 end if;
                              end loop;
                           end;
                        else
                           declare
                              At_Line : constant Natural := (if Prev > 0 then Prev else Head);
                              Title   : constant String := Title_On (Text (It.Line), It.Level);
                              Row     : constant String := Word (It.Head) & ":" & To_String (It.Written)
                                                           & (if Title = "" then "" else "  " & Title);
                           begin
                              Put_Line (Path & ":" & Image (It.Line) & ": " & Id & " is in the text and not in "
                                        & Outline_Path);
                              Put_Line ("  proposed: after line " & Image (At_Line) & "   " & Row);
                              if Dry_Run or else Ask ("  add it?", All_Rows_Yes) then
                                 Add_To (After, At_Line, Row & ASCII.LF);
                                 Append (Filemap_Add, Id & ":" & Name & ASCII.LF);
                                 Added := Added + 1;
                              else
                                 Left := Left + 1;
                              end if;
                           end;
                        end if;
                     end;
                  end if;
               end loop;
               if Ends > 0 then
                  Prev := Ends;
               end if;
            end;
         end loop;
      end One_Directory;
   begin
      All_Rows_Yes := False;
      if O.Has_Volumes then
         for V of Q.Volumes loop
            One_Directory (To_String (V.Src_Dir), To_String (V.Uuid));
         end loop;
      else
         One_Directory (To_String (Q.Src_Dir), "");
      end if;
      if Dry_Run or else After.Is_Empty then
         return;
      end if;
      Replace_File (Outline_Path, Inserted (Files.Read (Outline_Path), After, None));
      declare
         Map : constant String := To_String (Q.Filemap_Path);
      begin
         if Map /= "" and then Ada.Directories.Exists (Map) then
            declare
               Old : constant String := Files.Read (Map);
            begin
               Replace_File (Map, Old & (if Old /= "" and then Old (Old'Last) /= ASCII.LF then (1 => ASCII.LF) else "")
                             & To_String (Filemap_Add));
            end;
         end if;
      end;
   end Add_Units;

   -- ── order ────────────────────────────────────────────────────────────────

   type Chunk is record
      Unit : Natural;               -- the unit's place in the outline (0: before the first unit heading)
      File : Positive;
   end record;
   package Chunk_Vectors is new Ada.Containers.Vectors (Positive, Chunk);

   procedure Move_Sections (Q : Build.Request; Dry_Run : Boolean; Moved, Left : in out Natural) is
      O       : constant Outline.Outline_Type := Build.Parse_Outline (To_String (Q.Outline_Path));
      Paths   : constant Lines.Vector := Book_Files (Q);
      Chunks  : Chunk_Vectors.Vector;
      --  for every chunk its preamble, and for every section row its block, wherever it stands
      package Chunk_Text is new Ada.Containers.Indefinite_Ordered_Maps (Positive, String);
      Pre     : Chunk_Text.Map;
      package Section_Text is new Ada.Containers.Indefinite_Ordered_Maps (Positive, String);
      Blocks  : Section_Text.Map;   -- row index -> text
      Home    : Section_Text.Map;   -- row index -> the file it stands in
      Unit_At : array (1 .. Natural (O.Rows.Length)) of Natural := [others => 0];   -- unit row -> chunk
      Order   : array (1 .. Natural (O.Rows.Length)) of Natural := [others => 0];   -- rows in the order of the text
      Count   : Natural := 0;
      Wrong   : Boolean := False;
      All_Yes : Boolean := False;      -- the move is one question of its own
   begin
      for F in 1 .. Natural (Paths.Length) loop
         declare
            Text    : constant Lines.Vector := Split (Files.Read (Paths (F)));
            Items   : constant Materialize.Item_Vectors.Vector := Items_In (Q, Paths (F));
            Current : Natural := 0;      -- the section row being collected (0: a preamble)
            Line    : Positive := 1;

            procedure Open_Chunk (Unit : Natural) is
            begin
               Chunks.Append (Chunk'(Unit, F));
               Pre.Insert (Chunks.Last_Index, "");
               if Unit > 0 then
                  Unit_At (Unit) := Chunks.Last_Index;
               end if;
               Current := 0;
            end Open_Chunk;

            procedure Take (Upto : Natural) is
               Part : Unbounded_String;
            begin
               while Line <= Upto and then Line <= Natural (Text.Length) loop
                  Append (Part, Text (Line));
                  Line := Line + 1;
               end loop;
               if Current = 0 then
                  Pre.Replace (Chunks.Last_Index, Pre.Element (Chunks.Last_Index) & To_String (Part));
               else
                  Blocks.Replace (Current, Blocks.Element (Current) & To_String (Part));
               end if;
            end Take;
         begin
            Open_Chunk (0);
            for It of Items loop
               declare
                  Id : constant String := To_String (It.Id);
               begin
                  if O.By_Uuid.Contains (Id) then
                     declare
                        I : constant Positive := O.By_Uuid.Element (Id);
                        E : constant Outline.Row := O.Rows (I);
                     begin
                        if It.Level = 1 and then E.K not in Outline.Section | Outline.Figure then
                           Take (It.Line - 1);
                           Open_Chunk (I);
                        elsif E.K = Outline.Section and then It.Head = 's'
                          and then (It.Level >= 2 or else It.Place = Materialize.Bold_Lead)
                        then
                           if Blocks.Contains (I) then
                              --  a second mention: a heading is the section itself, a paragraph is left in place
                              if It.Level >= 2 then
                                 Put_Line (Paths (F) & ":" & Image (It.Line) & ": " & Id & " stands twice: nothing is moved");
                                 Left := Left + 1;
                                 return;
                              end if;
                           else
                              Take (It.Line - 1);
                              Current := I;
                              Blocks.Insert (I, "");
                              Home.Insert (I, Paths (F));
                              Count := Count + 1;
                              Order (Count) := I;
                           end if;
                        end if;
                     end;
                  end if;
               end;
            end loop;
            Take (Natural (Text.Length));
         end;
      end loop;

      --  is every section in its unit's chunk, and in outline order there?
      declare
         Last_Of : array (0 .. Natural (O.Rows.Length)) of Natural := [others => 0];
         Unit_Now : Natural;
      begin
         for K in 1 .. Count loop
            declare
               I : constant Positive := Order (K);
               E : constant Outline.Row := O.Rows (I);
            begin
               Unit_Now := O.By_Uuid.Element (To_String (E.Parent));
               if Unit_At (Unit_Now) = 0 then
                  null;                                    --  the unit has no heading: nowhere to move it to
               elsif Paths (Chunks (Unit_At (Unit_Now)).File) /= Home.Element (I) then
                  Put_Line (Home.Element (I) & ": " & To_String (E.Uuid) & " belongs under "
                            & To_String (E.Parent) & " in " & Paths (Chunks (Unit_At (Unit_Now)).File));
                  Wrong := True;
               elsif Last_Of (Unit_Now) > I then
                  Put_Line (Home.Element (I) & ": " & To_String (E.Uuid) & " stands after "
                            & To_String (O.Rows (Last_Of (Unit_Now)).Uuid) & ", the outline has it before");
                  Wrong := True;
               end if;
               Last_Of (Unit_Now) := Natural'Max (Last_Of (Unit_Now), I);
            end;
         end loop;
      exception
         when Constraint_Error =>
            return;
      end;
      if not Wrong then
         return;
      end if;
      if Dry_Run then
         Moved := Moved + 1;
         return;
      elsif not Ask ("move the text to match the order of the outline?", All_Yes) then
         Left := Left + 1;
         return;
      end if;

      for F in 1 .. Natural (Paths.Length) loop
         declare
            Result : Unbounded_String;

            --  a piece that does not end with a blank line gets one before the next heading
            procedure Put_Piece (S : String) is
               R : constant String := To_String (Result);
            begin
               if S = "" then
                  return;
               end if;
               if R'Length > 1 and then R (R'Last - 1 .. R'Last) /= ASCII.LF & ASCII.LF then
                  Append (Result, ASCII.LF);
               end if;
               Append (Result, S);
            end Put_Piece;
         begin
            for C in 1 .. Natural (Chunks.Length) loop
               if Chunks (C).File = F then
                  Put_Piece (Pre.Element (C));
                  --  the sections of this unit in outline order, from wherever they stood
                  for I in 1 .. Natural (O.Rows.Length) loop
                     if Blocks.Contains (I) and then Chunks (C).Unit > 0
                       and then O.Rows (I).Parent = O.Rows (Chunks (C).Unit).Uuid
                     then
                        Put_Piece (Blocks.Element (I));
                     end if;
                  end loop;
               end if;
            end loop;
            --  a section of a unit that has no heading stays where it was
            for I of Order (1 .. Count) loop
               if Home.Element (I) = Paths (F) and then Unit_At (O.By_Uuid.Element (To_String (O.Rows (I).Parent))) = 0
               then
                  Put_Piece (Blocks.Element (I));
               end if;
            end loop;
            declare
               R    : constant String := To_String (Result);
               Last : Natural := R'Last;
            begin
               while Last > R'First and then R (Last) = ASCII.LF and then R (Last - 1) = ASCII.LF loop
                  Last := Last - 1;
               end loop;
               if R (R'First .. Last) /= Files.Read (Paths (F)) then
                  Replace_File (Paths (F), R (R'First .. Last));
               end if;
            end;
         end;
      end loop;
      Moved := Moved + 1;
   end Move_Sections;

   -- ── rows for what the text declares ──────────────────────────────────────

   type Missing is record
      Path    : Unbounded_String;
      Line    : Positive;
      After   : Natural;            -- the outline line the row goes after
      Anchor  : Unbounded_String;   -- the listed entry it follows
      Head    : Character;
      Depth   : Natural;
      Written : Unbounded_String;
      Title   : Unbounded_String;
      Count   : Unbounded_String;
      In_Toc  : Boolean;
   end record;
   package Missing_Vectors is new Ada.Containers.Vectors (Positive, Missing);

   function Find_Missing (Q : Build.Request; O : Outline.Outline_Type) return Missing_Vectors.Vector is
      R    : Missing_Vectors.Vector;
      Seen : Sets.Set;
   begin
      for Path of Book_Files (Q) loop
         declare
            Text    : constant Lines.Vector := Split (Files.Read (Path));
            Sec_At  : Natural := 0;      -- outline index the next missing section follows
            Fig_At  : Natural := 0;
         begin
            for It of Items_In (Q, Path) loop
               declare
                  Id : constant String := To_String (It.Id);
               begin
                  if O.By_Uuid.Contains (Id) then
                     declare
                        I : constant Positive := O.By_Uuid.Element (Id);
                        K : constant Outline.Kind := O.Rows (I).K;
                     begin
                        if It.Level = 1 and then K not in Outline.Section | Outline.Figure then
                           Sec_At := I;
                           Fig_At := I;
                        elsif K = Outline.Section and then (It.Level >= 2 or else It.Place = Materialize.Bold_Lead) then
                           Sec_At := I;
                        elsif K = Outline.Figure and then It.Place in Materialize.Line_Lead | Materialize.Image_Lead then
                           Fig_At := I;
                        end if;
                     end;
                  elsif Materialize.Declares (It) and then not Seen.Contains (Id)
                    and then (if It.Head = 'f' then Fig_At else Sec_At) > 0
                  then
                     declare
                        At_Row : constant Outline.Row := O.Rows (if It.Head = 'f' then Fig_At else Sec_At);
                     begin
                        Seen.Insert (Id);
                        R.Append (Missing'
                          (Path    => To_Unbounded_String (Path),
                           Line    => It.Line,
                           After   => At_Row.Line,
                           Anchor  => At_Row.Uuid,
                           Head    => It.Head,
                           Depth   => (if It.Head = 'f' then 0
                                       elsif It.Digit > 0 then It.Digit elsif It.Level >= 2 then It.Level - 1 else 2),
                           Written => It.Written,
                           Title   => To_Unbounded_String (Title_On (Text (It.Line), It.Level)),
                           Count   => It.Count,
                           In_Toc  => It.Level > 0));
                     end;
                  end if;
               end;
            end loop;
         end;
      end loop;
      return R;
   end Find_Missing;

   procedure Report_Missing (Q : Build.Request) is
      O : constant Outline.Outline_Type := Build.Parse_Outline (To_String (Q.Outline_Path));
      M : constant Missing_Vectors.Vector := Find_Missing (Q, O);
   begin
      if not M.Is_Empty then
         Put_Line (Standard_Error, "buildabook: lint: " & Image (Natural (M.Length))
                   & " entr" & (if Natural (M.Length) = 1 then "y is" else "ies are") & " in the text and not in "
                   & To_String (Q.Outline_Path) & " (first: " & To_String (M (1).Path) & ":" & Image (M (1).Line) & " "
                   & To_String (M (1).Written) & "); `buildabook titles` proposes where they go");
      end if;
   exception
      when others =>
         null;       --  a project that cannot be read: the build says what is wrong with it
   end Report_Missing;

   function Row_Text (M : Missing) return String is
      Prefix : constant String := (if M.Head = 'f' then "fig" else "sec" & Image (M.Depth));
      Title  : constant String := To_String (M.Title);
   begin
      return (if Length (M.Count) > 0 then Prefix & ":count:" & To_String (M.Count) & ASCII.LF else "")
        & Prefix & ":" & To_String (M.Written) & (if Title = "" then "" else "  " & Title) & ASCII.LF;
   end Row_Text;

   procedure Add_Rows (Q : Build.Request; Dry_Run : Boolean; Added, Left : in out Natural) is
      Outline_Path : constant String := To_String (Q.Outline_Path);
      --  the outline with what the text declares: the numbers that have to stay
      Before  : Outline.Outline_Type;
      Places  : Build.Place_Vectors.Vector;
      Listed  : constant Outline.Outline_Type := Build.Parse_Outline (Outline_Path);
      All_M   : constant Missing_Vectors.Vector := Find_Missing (Q, Listed);
      Taken   : Missing_Vectors.Vector;
      After   : Line_Maps.Map;
      Changed : Line_Maps.Map;
      Saved   : Text_Maps.Map;
      K       : Positive := 1;
   begin
      if All_M.Is_Empty then
         return;
      end if;
      Build.Find_Headings (Q, Before, Places);

      --  the rows that go in after one line are proposed together
      while K <= Natural (All_M.Length) loop
         declare
            Last : Positive := K;
         begin
            while Last < Natural (All_M.Length) and then All_M (Last + 1).After = All_M (K).After
              and then All_M (Last + 1).Path = All_M (K).Path
            loop
               Last := Last + 1;
            end loop;
            Put_Line (To_String (All_M (K).Path) & ":" & Image (All_M (K).Line) & ": " & Image (Last - K + 1)
                      & " in the text and not in " & Outline_Path);
            Put_Line ("  proposed: after line " & Image (All_M (K).After) & " (" & To_String (All_M (K).Anchor) & ")");
            for J in K .. Last loop
               declare
                  Row : constant String := Row_Text (All_M (J));
               begin
                  for Part of Split (Row) loop
                     Put ("    " & Part);
                  end loop;
               end;
            end loop;
            if Dry_Run or else Ask ("  add them?", All_Rows_Yes) then
               --  statements and figures are not in the table of contents: their rows say so
               declare
                  Block : Unbounded_String;
                  Off   : Character := ' ';
                  procedure Toc (Head : Character) is
                  begin
                     if Head /= Off then
                        if Off /= ' ' then
                           Append (Block, Word (Off) & ":default:toc" & ASCII.LF);
                        end if;
                        if Head /= ' ' then
                           Append (Block, Word (Head) & ":none:toc" & ASCII.LF);
                        end if;
                        Off := Head;
                     end if;
                  end Toc;
               begin
                  for J in K .. Last loop
                     Toc (if All_M (J).In_Toc then ' ' else All_M (J).Head);
                     Append (Block, Row_Text (All_M (J)));
                     Taken.Append (All_M (J));
                  end loop;
                  Toc (' ');
                  Add_To (After, All_M (K).After, To_String (Block));
               end;
               Added := Added + Last - K + 1;
            else
               Left := Left + Last - K + 1;
            end if;
            K := Last + 1;
         end;
      end loop;
      if Dry_Run or else Taken.Is_Empty then
         return;
      end if;

      --  a written depth is the depth the bare rows after it take: give those that follow their own
      declare
         Text : constant Lines.Vector := Split (Files.Read (Outline_Path));
      begin
         for E of Listed.Rows loop
            if E.K = Outline.Section and then E.Line > 0
              and then (for some M of Taken => M.After < E.Line
                          and then To_String (Listed.Rows (Listed.By_Uuid.Element (To_String (M.Anchor))).Uuid) /= ""
                          and then (M.Anchor = E.Parent
                                    or else Listed.Rows (Listed.By_Uuid.Element (To_String (M.Anchor))).Parent = E.Parent))
            then
               declare
                  Line  : constant String := Text (E.Line);
                  Colon : constant Natural := Ada.Strings.Fixed.Index (Line, ":");
               begin
                  if Colon > Line'First and then Line (Colon - 1) not in '1' .. '9' then
                     Changed.Include (E.Line, Line (Line'First .. Colon - 1) & Image (E.Depth) & Line (Colon .. Line'Last));
                  end if;
               end;
            end if;
         end loop;
      end;

      Saved.Insert (Outline_Path, Files.Read (Outline_Path));
      --  the number a token declared is now the row's: take |count: off the token
      for M of Taken loop
         if Length (M.Count) > 0 then
            declare
               Path : constant String := To_String (M.Path);
               Text : Lines.Vector := Split (Files.Read (Path));
               Line : constant String := Text (M.Line);
               Flag : constant String := "|count:" & To_String (M.Count);
               Mark : constant Natural := Ada.Strings.Fixed.Index (Line, Flag);
               R    : Unbounded_String;
            begin
               if not Saved.Contains (Path) then
                  Saved.Insert (Path, Files.Read (Path));
               end if;
               if Mark > 0 then
                  Text.Replace_Element (M.Line, Line (Line'First .. Mark - 1) & Line (Mark + Flag'Length .. Line'Last));
                  for L of Text loop
                     Append (R, L);
                  end loop;
                  Replace_File (Path, To_String (R));
               end if;
            end;
         end if;
      end loop;
      Replace_File (Outline_Path, Inserted (Saved.Element (Outline_Path), After, Changed));

      --  nothing may have moved
      declare
         Now    : Outline.Outline_Type;
         Why    : Unbounded_String;
      begin
         begin
            Build.Find_Headings (Q, Now, Places);
            for E of Before.Rows loop
               declare
                  Id : constant String := To_String (E.Uuid);
               begin
                  if not Now.By_Uuid.Contains (Id) then
                     Why := To_Unbounded_String (Id & " would be lost");
                  else
                     declare
                        N : constant Outline.Row := Now.Rows (Now.By_Uuid.Element (Id));
                     begin
                        if Outline.Display (N) /= Outline.Display (E) or else N.Depth /= E.Depth or else N.Toc /= E.Toc then
                           Why := To_Unbounded_String
                             (Id & " would change from " & Outline.Display (E) & " to " & Outline.Display (N));
                        end if;
                     end;
                  end if;
               end;
               exit when Length (Why) > 0;
            end loop;
         exception
            when X : Build.Build_Error | Outline.Outline_Error =>
               Why := To_Unbounded_String (Ada.Exceptions.Exception_Message (X));
         end;
         if Length (Why) > 0 then
            for C in Saved.Iterate loop
               Replace_File (Text_Maps.Key (C), Text_Maps.Element (C));
            end loop;
            Put_Line ("the rows are not added, the files are as they were: " & To_String (Why));
            Left := Left + Added;
            Added := 0;
         end if;
      end;
   end Add_Rows;

end Rows;
