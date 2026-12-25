--  titles.adb -- see titles.ads.

with Ada.Containers.Vectors;
with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Ada.Text_IO;

with GNAT.OS_Lib;

with Files;
with Outline;
with Rows;
with Shell;

package body Titles is

   use Ada.Strings.Unbounded;
   use Ada.Text_IO;
   use type Outline.Kind;

   Now     : constant Long_Long_Integer := Long_Long_Integer'Last;   -- changed and not committed
   Unknown : constant Long_Long_Integer := -1;

   --  one line of a file to be rewritten
   type Edit is record
      Path  : Unbounded_String;
      Line  : Positive;
      Text  : Unbounded_String;
   end record;
   package Edit_Vectors is new Ada.Containers.Vectors (Positive, Edit);

   function Quoted (S : String) return String is
      R : Unbounded_String := To_Unbounded_String ("'");
   begin
      for C of S loop
         if C = ''' then
            Append (R, "'\''");
         else
            Append (R, C);
         end if;
      end loop;
      return To_String (R) & "'";
   end Quoted;

   --  S as a POSIX extended regular expression that matches only S
   function Literal (S : String) return String is
      R : Unbounded_String;
   begin
      for C of S loop
         if C in '.' | '[' | ']' | '*' | '^' | '$' | '(' | ')' | '+' | '?' | '{' | '}' | '|' | '\' then
            Append (R, '\');
         end if;
         Append (R, C);
      end loop;
      return To_String (R);
   end Literal;

   --  When the entry Id got the title Title in the file Path, in seconds: the newest commit that changed how often a
   --  line of the file has the id and then that title.  The words between them are not looked at, so a commit that
   --  only rewrites the token around the id (a slug, other brackets) does not count.
   function Since (Path, Id, Title : String) return Long_Long_Integer is
      Dir  : constant String := Ada.Directories.Containing_Directory (Ada.Directories.Full_Name (Path));
      Name : constant String := Ada.Directories.Simple_Name (Path);
      Git  : constant String := "git -C " & Quoted (Dir) & " ";
      Pattern : constant String :=
        Id & "(-[a-z0-9-]+)?[^[:alnum:]]*" & Literal (Title) & "[[:blank:]]*($|[^[:alnum:][:blank:]])";
   begin
      if Shell.Run (Git & "ls-files --error-unmatch -- " & Quoted (Name) & " >/dev/null 2>&1") /= 0 then
         return Unknown;
      end if;
      if Shell.Run (Git & "show " & Quoted ("HEAD:./" & Name) & " 2>/dev/null | grep -Eq -- " & Quoted (Pattern)) /= 0 then
         return (if Shell.Run ("grep -Eq -- " & Quoted (Pattern) & " " & Quoted (Path)) = 0 then Now else Unknown);
      end if;
      declare
         Out_Text : constant String := Shell.Capture
           (Git & "log -1 --format=%ct --pickaxe-regex -S" & Quoted (Pattern) & " -- " & Quoted (Name));
         Last : Natural := Out_Text'First - 1;
      begin
         while Last < Out_Text'Last and then Out_Text (Last + 1) in '0' .. '9' loop
            Last := Last + 1;
         end loop;
         return (if Last < Out_Text'First then Unknown else Long_Long_Integer'Value (Out_Text (Out_Text'First .. Last)));
      end;
   end Since;

   --  the first and last character of line Number of Text, the line end (LF, CR) left out
   procedure Find_Line (Text : String; Number : Positive; First, Last : out Natural) is
      Line : Positive := 1;
   begin
      First := Text'First;
      while Line < Number and then First <= Text'Last loop
         if Text (First) = ASCII.LF then
            Line := Line + 1;
         end if;
         First := First + 1;
      end loop;
      Last := First - 1;
      while Last < Text'Last and then Text (Last + 1) /= ASCII.LF loop
         Last := Last + 1;
      end loop;
      if Last >= First and then Text (Last) = ASCII.CR then
         Last := Last - 1;
      end if;
   end Find_Line;

   function Trimmed (S : String) return String is
      F : Natural := S'First;
      L : Natural := S'Last;
   begin
      while F <= L and then S (F) in ' ' | ASCII.HT loop
         F := F + 1;
      end loop;
      while L >= F and then S (L) in ' ' | ASCII.HT loop
         L := L - 1;
      end loop;
      return S (F .. L);
   end Trimmed;

   --  an outline row with Title for its title: what stands up to the id (and its slug) is kept
   function Row_Line (Line, Id, Old, Title : String) return String is
      At_Id : constant Natural := Ada.Strings.Fixed.Index (Line, Id);
      K     : Natural := At_Id + Id'Length;
   begin
      while K <= Line'Last and then Line (K) in 'a' .. 'z' | '0' .. '9' | '-' loop
         K := K + 1;
      end loop;
      if Old = "" then
         return Line (Line'First .. K - 1) & "  " & Title;
      end if;
      while K <= Line'Last and then Line (K) in ' ' | ASCII.HT loop
         K := K + 1;
      end loop;
      return Line (Line'First .. K - 1) & Title;
   end Row_Line;

   --  A heading line with Title for the title Old.  "" when Old is not written out there as it stands (it holds a
   --  reference, say), so that only a person can change it.
   function Heading_Line (Line, Id, Old, Title : String) return String is
   begin
      if Old = "" then
         declare
            Close : constant Natural := Ada.Strings.Fixed.Index (Line, "]]", Ada.Strings.Fixed.Index (Line, Id));
         begin
            return (if Close = 0 then "" else Line (Line'First .. Close + 1) & " " & Title & Line (Close + 2 .. Line'Last));
         end;
      end if;
      declare
         At_Old : constant Natural := Ada.Strings.Fixed.Index (Line, Old);
      begin
         if At_Old = 0 or else Ada.Strings.Fixed.Index (Line (At_Old + 1 .. Line'Last), Old) /= 0 then
            return "";
         end if;
         return Line (Line'First .. At_Old - 1) & Title & Line (At_Old + Old'Length .. Line'Last);
      end;
   end Heading_Line;

   --  Write the edits of one file: to a new file beside it, renamed over it.
   procedure Write_File (Path : String; Edits : Edit_Vectors.Vector) is
      Text : Unbounded_String := To_Unbounded_String (Files.Read (Path));
   begin
      for E of Edits loop
         if To_String (E.Path) = Path then
            declare
               S : constant String := To_String (Text);
               First, Last : Natural;
            begin
               Find_Line (S, E.Line, First, Last);
               Text := To_Unbounded_String (S (S'First .. First - 1) & To_String (E.Text) & S (Last + 1 .. S'Last));
            end;
         end if;
      end loop;
      declare
         Tmp : constant String := Path & ".titles-new";
         Done : Boolean;
      begin
         Files.Write_Text (Tmp, Text);
         GNAT.OS_Lib.Rename_File (Tmp, Path, Done);
         if not Done then
            raise Program_Error with "cannot replace " & Path;
         end if;
      end;
   end Write_File;

   -- ── depths ───────────────────────────────────────────────────────────────
   --  The outline sets the depth of a section; the number of # on its heading (and a digit on its token) says it too.

   function Image (N : Natural) return String is
     (Ada.Strings.Fixed.Trim (Natural'Image (N), Ada.Strings.Left));

   --  # and ###### are the ends: a section of depth 5 or more stands under ######
   function Marks (Depth : Positive) return Positive is (Positive'Min (Depth + 1, 6));

   function Depth_Applies (Row : Outline.Row; P : Build.Heading_Place) return Boolean is
     (Row.K = Outline.Section and then not Row.Named and then P.Level > 1);

   function Depth_Differs (Row : Outline.Row; P : Build.Heading_Place) return Boolean is
     (Depth_Applies (Row, P) and then (P.Level /= Marks (Row.Depth) or else (P.Digit > 0 and then P.Digit /= Row.Depth)));

   function Text_Depth (P : Build.Heading_Place) return Positive is
     (if P.Digit > 0 then P.Digit else P.Level - 1);

   --  when the heading of Id in Path got its number of #
   function Heading_Depth_Since (Path, Id : String; Level : Positive) return Long_Long_Integer is
      Dir  : constant String := Ada.Directories.Containing_Directory (Ada.Directories.Full_Name (Path));
      Name : constant String := Ada.Directories.Simple_Name (Path);
      Git  : constant String := "git -C " & Quoted (Dir) & " ";
      Pattern : constant String := "^#{" & Image (Level) & "}[[:blank:]].*" & Id & "([^0-9]|$)";
   begin
      if Shell.Run (Git & "ls-files --error-unmatch -- " & Quoted (Name) & " >/dev/null 2>&1") /= 0 then
         return Unknown;
      end if;
      if Shell.Run (Git & "show " & Quoted ("HEAD:./" & Name) & " 2>/dev/null | grep -Eq -- " & Quoted (Pattern)) /= 0 then
         return Now;
      end if;
      declare
         Out_Text : constant String := Shell.Capture
           (Git & "log -1 --format=%ct --pickaxe-regex -S" & Quoted (Pattern) & " -- " & Quoted (Name));
         Last : Natural := Out_Text'First - 1;
      begin
         while Last < Out_Text'Last and then Out_Text (Last + 1) in '0' .. '9' loop
            Last := Last + 1;
         end loop;
         return (if Last < Out_Text'First then Unknown else Long_Long_Integer'Value (Out_Text (Out_Text'First .. Last)));
      end;
   end Heading_Depth_Since;

   --  When the outline gave Id its depth.  A depth can come from the row's digit or from the s+ and s- lines before it,
   --  so the outline of each commit is read, newest first, for as long as it gives the same depth.
   function Outline_Depth_Since (Path, Id : String; Depth : Positive) return Long_Long_Integer is
      Dir  : constant String := Ada.Directories.Containing_Directory (Ada.Directories.Full_Name (Path));
      Name : constant String := Ada.Directories.Simple_Name (Path);
      Git  : constant String := "git -C " & Quoted (Dir) & " ";
      Old  : constant String := Path & ".titles-rev";
      Since_Time : Long_Long_Integer := Now;
   begin
      if Shell.Run (Git & "ls-files --error-unmatch -- " & Quoted (Name) & " >/dev/null 2>&1") /= 0 then
         return Unknown;
      end if;
      declare
         Log : constant String := Shell.Capture (Git & "log --format=%H:%ct -- " & Quoted (Name));
         First : Natural := Log'First;
      begin
         while First <= Log'Last loop
            declare
               Stop  : Natural := First;
               Colon : Natural;
            begin
               while Stop <= Log'Last and then Log (Stop) /= ASCII.LF loop
                  Stop := Stop + 1;
               end loop;
               Colon := Ada.Strings.Fixed.Index (Log (First .. Stop - 1), ":");
               exit when Colon = 0;
               exit when Shell.Run (Git & "show " & Quoted (Log (First .. Colon - 1) & ":./" & Name) & " > "
                                    & Quoted (Ada.Directories.Full_Name (Old)) & " 2>/dev/null") /= 0;
               declare
                  O : constant Outline.Outline_Type := Outline.Load (Old);
               begin
                  exit when not O.By_Uuid.Contains (Id) or else O.Rows (O.By_Uuid.Element (Id)).Depth /= Depth;
                  Since_Time := Long_Long_Integer'Value (Log (Colon + 1 .. Stop - 1));
               end;
               First := Stop + 1;
            end;
         end loop;
      exception
         when others => null;      --  an older outline that no longer reads: the history ends there
      end;
      if Ada.Directories.Exists (Old) then
         Ada.Directories.Delete_File (Old);
      end if;
      return Since_Time;
   end Outline_Depth_Since;

   --  a heading line with Depth for its depth: the number of #, and the digit of the token if it has one
   function Deepened (Line, Id : String; Depth : Positive) return String is
      Hashes : Natural := Line'First;
      At_Id  : Natural;
      R      : Unbounded_String;
   begin
      while Hashes <= Line'Last and then Line (Hashes) = '#' loop
         Hashes := Hashes + 1;
      end loop;
      R := To_Unbounded_String ((1 .. Marks (Depth) => '#') & Line (Hashes .. Line'Last));
      At_Id := Index (R, Id);
      if At_Id > 2 and then Element (R, At_Id - 1) = ':' and then Element (R, At_Id - 2) in '1' .. '9' then
         Replace_Element (R, At_Id - 2, Image (Depth) (1));
      end if;
      return To_String (R);
   end Deepened;

   --  an outline row with the depth written on it
   function With_Digit (Line : String; Depth : Positive) return String is
      Colon : constant Natural := Ada.Strings.Fixed.Index (Line, ":");
      Last  : Natural := Colon - 1;
   begin
      if Line (Last) in '1' .. '9' then
         Last := Last - 1;
      end if;
      return Line (Line'First .. Last) & Image (Depth) & Line (Colon .. Line'Last);
   end With_Digit;

   function Line_Of (Path : String; Number : Positive; Edits : Edit_Vectors.Vector) return String is
   begin
      for E of Edits loop
         if To_String (E.Path) = Path and then E.Line = Number then
            return To_String (E.Text);
         end if;
      end loop;
      declare
         Text : constant String := Files.Read (Path);
         First, Last : Natural;
      begin
         Find_Line (Text, Number, First, Last);
         return Text (First .. Last);
      end;
   end Line_Of;

   procedure Set_Line (Path : String; Number : Positive; Text : String; Edits : in out Edit_Vectors.Vector) is
   begin
      for K in 1 .. Natural (Edits.Length) loop
         if To_String (Edits (K).Path) = Path and then Edits (K).Line = Number then
            Edits.Replace_Element (K, Edit'(Edits (K).Path, Number, To_Unbounded_String (Text)));
            return;
         end if;
      end loop;
      Edits.Append (Edit'(To_Unbounded_String (Path), Number, To_Unbounded_String (Text)));
   end Set_Line;

   --  Writing a digit on a row moves the layer the bare rows after it take.  Give every row that would move the depth
   --  it is meant to have.  False when the outline then does not read (an s+ or s- no longer fits).
   function Hold_Depths
     (Path : String; O : Outline.Outline_Type; Wanted : Outline.Outline_Type; Edits : in out Edit_Vectors.Vector)
      return Boolean
   is
      Trial : constant String := Path & ".titles-rev";
      Good  : Boolean := False;
   begin
      for Round in 1 .. O.Rows.Last_Index + 1 loop
         declare
            Copy  : Edit_Vectors.Vector;
            Moved : Boolean := False;
         begin
            for E of Edits loop
               if To_String (E.Path) = Path then
                  Copy.Append (Edit'(To_Unbounded_String (Trial), E.Line, E.Text));
               end if;
            end loop;
            Files.Write_Text (Trial, To_Unbounded_String (Files.Read (Path)));
            if not Copy.Is_Empty then
               Write_File (Trial, Copy);
            end if;
            declare
               T : constant Outline.Outline_Type := Outline.Load (Trial);
            begin
               for I in 1 .. O.Rows.Last_Index loop
                  declare
                     R : constant Outline.Row := Wanted.Rows (I);
                     Id : constant String := To_String (R.Uuid);
                  begin
                     if R.K = Outline.Section and then not R.Named
                       and then T.Rows (T.By_Uuid.Element (Id)).Depth /= R.Depth
                     then
                        Set_Line (Path, R.Line, With_Digit (Line_Of (Path, R.Line, Edits), R.Depth), Edits);
                        Moved := True;
                        exit;      --  one at a time: the rows after it may follow by themselves
                     end if;
                  end;
               end loop;
            end;
            if not Moved then
               Good := True;
               exit;
            end if;
         end;
      end loop;
      Ada.Directories.Delete_File (Trial);
      return Good;
   exception
      when Outline.Outline_Error =>
         if Ada.Directories.Exists (Trial) then
            Ada.Directories.Delete_File (Trial);
         end if;
         return False;
   end Hold_Depths;

   procedure Lint (Q : Build.Request; Ok : out Boolean) is
      O      : Outline.Outline_Type;
      Places : Build.Place_Vectors.Vector;
   begin
      Ok := True;
      Rows.Report_Missing (Q);
      O := Build.Parse_Outline (To_String (Q.Outline_Path));
      --  an outline without titles or sections has nothing that can disagree: the chapters are not read for it
      if (for all R of O.Rows => Length (R.Title) = 0 and then R.K /= Outline.Section) then
         return;
      end if;
      Build.Find_Headings (Q, O, Places);
      for P of Places loop
         declare
            Row  : constant Outline.Row := O.Rows (P.Index);
            Mine : constant String := Trimmed (To_String (Row.Title));
            Head : constant String := To_String (P.Title);
         begin
            if Mine /= "" and then Head /= "" and then Mine /= Head then
               Put_Line (Standard_Error, "buildabook: lint: " & To_String (P.Path) & ":"
                         & Ada.Strings.Fixed.Trim (Positive'Image (P.Line), Ada.Strings.Left) & ": " & To_String (Row.Uuid)
                         & " is """ & Head & """ here and """ & Mine & """ in " & To_String (Q.Outline_Path));
               Ok := False;
            end if;
            if Depth_Differs (Row, P) then
               Put_Line (Standard_Error, "buildabook: lint: " & To_String (P.Path) & ":"
                         & Ada.Strings.Fixed.Trim (Positive'Image (P.Line), Ada.Strings.Left) & ": " & To_String (Row.Uuid)
                         & " is depth " & Image (Text_Depth (P)) & " here and depth " & Image (Row.Depth) & " in "
                         & To_String (Q.Outline_Path));
               Ok := False;
            end if;
         end;
      end loop;
   exception
      when others =>
         Ok := True;
   end Lint;

   procedure Reconcile (Q : Build.Request; Dry_Run : Boolean; Ok : out Boolean) is
      O       : Outline.Outline_Type;
      Places  : Build.Place_Vectors.Vector;
      Edits   : Edit_Vectors.Vector;
      Left    : Natural := 0;
      Changed : Natural := 0;
      Outline_Path : constant String := To_String (Q.Outline_Path);
      Wanted  : Outline.Outline_Type;     -- the outline with the depths that are to hold
      Deeper  : Edit_Vectors.Vector;      -- the outline rows given a depth, applied only if the result reads
      From_Text : Natural := 0;
      Added     : Natural := 0;
      Moved     : Natural := 0;
   begin
      --  the chapters first, then the order of the sections: what follows reads each entry where it belongs
      Rows.Add_Units (Q, Dry_Run, Added, Left);
      Rows.Move_Sections (Q, Dry_Run, Moved, Left);
      Build.Find_Headings (Q, O, Places);
      Wanted := O;
      --  every difference is decided before anything is written: writing would make the file the newer one
      for P of Places loop
         declare
            Row   : constant Outline.Row := O.Rows (P.Index);
            Id    : constant String := To_String (Row.Uuid);
            Path  : constant String := To_String (P.Path);
            Mine  : constant String := Trimmed (To_String (Row.Title));   -- the outline's
            Head  : constant String := To_String (P.Title);
            Where : constant String := Path & ":" & Ada.Strings.Fixed.Trim (Positive'Image (P.Line), Ada.Strings.Left);
            Keep  : Character := ' ';                                      -- 'o' or 'h'
            Why   : Unbounded_String;
         begin
            --  a name declared in the text has no row in the outline to keep current
            if Row.Named or else Mine = Head then
               goto Next;
            elsif Head = "" then
               Keep := 'o';
               Why := To_Unbounded_String ("the heading has none");
            elsif Mine = "" then
               Keep := 'h';
               Why := To_Unbounded_String ("the outline has none");
            else
               declare
                  Outline_Time : constant Long_Long_Integer := Since (Outline_Path, Id, Mine);
                  Heading_Time : constant Long_Long_Integer := Since (Path, Id, Head);
               begin
                  if Outline_Time = Unknown or else Heading_Time = Unknown then
                     Why := To_Unbounded_String ("git has no history of one of them");
                  elsif Outline_Time = Heading_Time then
                     Why := To_Unbounded_String
                       (if Outline_Time = Now then "both are changed and not committed" else "one commit set both");
                  else
                     Keep := (if Outline_Time > Heading_Time then 'o' else 'h');
                     Why := To_Unbounded_String ("it is the newer in git");
                  end if;
               end;
            end if;

            if Keep = ' ' then
               Put_Line (Id & ": the titles differ and " & To_String (Why));
               Put_Line ("  outline  " & Mine);
               Put_Line ("  heading  " & Head & "   (" & Where & ")");
               if not Dry_Run then
                  loop
                     Put ("  keep the [o]utline's, the [h]eading's, or [s]kip? ");
                     Flush;
                     exit when End_Of_File;
                     declare
                        A : constant String := Trimmed (Get_Line);
                     begin
                        if A = "o" or else A = "h" then
                           Keep := A (A'First);
                        end if;
                        exit when A = "o" or else A = "h" or else A = "s";
                     end;
                  end loop;
                  New_Line;
               end if;
               if Keep = ' ' then
                  Left := Left + 1;
                  goto Next;
               end if;
            else
               Put_Line (Id & ": " & (if Keep = 'o' then "heading <- """ & Mine else "outline <- """ & Head)
                         & """  (" & To_String (Why) & ")");
            end if;

            declare
               Target : constant String := (if Keep = 'o' then Path else Outline_Path);
               Number : constant Positive := (if Keep = 'o' then P.Line else Row.Line);
               Text   : constant String := Files.Read (Target);
               First, Last : Natural;
            begin
               Find_Line (Text, Number, First, Last);
               declare
                  New_Line_Text : constant String :=
                    (if Keep = 'o' then Heading_Line (Text (First .. Last), Id, Head, Mine)
                     else Row_Line (Text (First .. Last), Id, Mine, Head));
               begin
                  if New_Line_Text = "" then
                     Put_Line ("  cannot rewrite " & Where & " (the heading holds more than the title): change it by hand");
                     Left := Left + 1;
                  else
                     Edits.Append (Edit'(To_Unbounded_String (Target), Number, To_Unbounded_String (New_Line_Text)));
                     Changed := Changed + 1;
                  end if;
               end;
            end;
            <<Next>>
            null;
         end;
      end loop;

      --  the depths, decided the same way
      for P of Places loop
         declare
            Row   : constant Outline.Row := O.Rows (P.Index);
            Id    : constant String := To_String (Row.Uuid);
            Path  : constant String := To_String (P.Path);
            Where : constant String := Path & ":" & Image (P.Line);
            Keep  : Character := ' ';
            Why   : Unbounded_String;
         begin
            if not Depth_Differs (Row, P) then
               goto Next_Depth;
            end if;
            declare
               Outline_Time : constant Long_Long_Integer := Outline_Depth_Since (Outline_Path, Id, Row.Depth);
               Heading_Time : constant Long_Long_Integer := Heading_Depth_Since (Path, Id, P.Level);
            begin
               if Outline_Time = Unknown or else Heading_Time = Unknown then
                  Why := To_Unbounded_String ("git has no history of one of them");
               elsif Outline_Time = Heading_Time then
                  Why := To_Unbounded_String
                    (if Outline_Time = Now then "both are changed and not committed" else "one commit set both");
               else
                  Keep := (if Outline_Time > Heading_Time then 'o' else 'h');
                  Why := To_Unbounded_String ("it is the newer in git");
               end if;
            end;
            if Keep = ' ' then
               Put_Line (Id & ": the depths differ and " & To_String (Why));
               Put_Line ("  outline  " & Image (Row.Depth));
               Put_Line ("  heading  " & Image (Text_Depth (P)) & "   (" & Where & ")");
               if not Dry_Run then
                  loop
                     Put ("  keep the [o]utline's, the [h]eading's, or [s]kip? ");
                     Flush;
                     exit when End_Of_File;
                     declare
                        A : constant String := Trimmed (Get_Line);
                     begin
                        if A = "o" or else A = "h" then
                           Keep := A (A'First);
                        end if;
                        exit when A = "o" or else A = "h" or else A = "s";
                     end;
                  end loop;
                  New_Line;
               end if;
               if Keep = ' ' then
                  Left := Left + 1;
                  goto Next_Depth;
               end if;
            else
               Put_Line (Id & ": " & (if Keep = 'o' then "heading <- depth " & Image (Row.Depth)
                                      else "outline <- depth " & Image (Text_Depth (P))) & "  (" & To_String (Why) & ")");
            end if;
            if Keep = 'o' then
               Set_Line (Path, P.Line, Deepened (Line_Of (Path, P.Line, Edits), Id, Row.Depth), Edits);
               Changed := Changed + 1;
            else
               declare
                  R : Outline.Row := O.Rows (P.Index);
               begin
                  R.Depth := Text_Depth (P);
                  Wanted.Rows.Replace_Element (P.Index, R);
                  Set_Line (Outline_Path, R.Line, With_Digit (Line_Of (Outline_Path, R.Line, Edits), R.Depth), Deeper);
                  From_Text := From_Text + 1;
                  --  its heading may still need the matching number of #
                  Set_Line (Path, P.Line, Deepened (Line_Of (Path, P.Line, Edits), Id, R.Depth), Edits);
               end;
            end if;
            <<Next_Depth>>
            null;
         end;
      end loop;

      if From_Text > 0 then
         --  the outline's title edits and depth edits are one file: merge, then check that it still reads
         declare
            All_Rows : Edit_Vectors.Vector;
         begin
            for E of Edits loop
               if To_String (E.Path) = Outline_Path then
                  All_Rows.Append (E);
               end if;
            end loop;
            for R of Wanted.Rows loop
               if R.K = Outline.Section and then not R.Named
                 and then (for some E of Deeper => E.Line = R.Line)
               then
                  Set_Line (Outline_Path, R.Line, With_Digit (Line_Of (Outline_Path, R.Line, All_Rows), R.Depth), All_Rows);
               end if;
            end loop;
            if Hold_Depths (Outline_Path, O, Wanted, All_Rows) then
               for E of All_Rows loop
                  Set_Line (Outline_Path, E.Line, To_String (E.Text), Edits);
               end loop;
               Changed := Changed + From_Text;
            else
               Put_Line ("the depths of the headings do not make an outline that reads (a section may go only one layer"
                         & " deeper at a time): change " & Outline_Path & " by hand");
               Left := Left + From_Text;
            end if;
         end;
      end if;

      if not Dry_Run then
         for K in 1 .. Natural (Edits.Length) loop
            --  each file once, at its first edit
            if (for all J in 1 .. K - 1 => Edits (J).Path /= Edits (K).Path) then
               Write_File (To_String (Edits (K).Path), Edits);
            end if;
         end loop;
      end if;
      Rows.Add_Rows (Q, Dry_Run, Added, Left);
      if Added > 0 then
         Put_Line (Image (Added) & (if Dry_Run then " row(s) would be added to " else " row(s) added to ") & Outline_Path);
      end if;
      if Moved > 0 then
         Put_Line (if Dry_Run then "the text would be put in the order of the outline"
                   else "the text is in the order of the outline");
      end if;
      Put_Line (Ada.Strings.Fixed.Trim (Natural'Image (Changed), Ada.Strings.Left)
                & (if Dry_Run then " line(s) would be rewritten, " else " line(s) rewritten, ")
                & Ada.Strings.Fixed.Trim (Natural'Image (Left), Ada.Strings.Left) & " left different");
      Ok := Left = 0 and then (Changed + Added + Moved = 0 or else not Dry_Run);
   end Reconcile;

end Titles;
