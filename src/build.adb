--  build.adb — the render orchestration.

with Ada.Calendar; use type Ada.Calendar.Time;
with Ada.Environment_Variables;
with Ada.Text_IO;
with Ada.Containers;
with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Containers.Vectors;
with Ada.Directories;
with Ada.Exceptions;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with Emit;
with Files;
with Materialize;
with Outline;
with Tokens;

package body Build is

   use Ada.Strings.Unbounded;
   use type Outline.Kind;
   use type Tokens.Occ_Kind;

   --  BUILDABOOK_TRACE=1 prints the time of each phase on standard error (for finding where a build spends it)
   Trace_On : constant Boolean := Ada.Environment_Variables.Exists ("BUILDABOOK_TRACE");
   T_Last   : Ada.Calendar.Time := Ada.Calendar.Clock;

   procedure Trace (Label : String) is
      Now : constant Ada.Calendar.Time := Ada.Calendar.Clock;
   begin
      if Trace_On then
         Ada.Text_IO.Put_Line
           (Ada.Text_IO.Standard_Error, "trace: " & Label & ":" & Duration'Image (Now - T_Last) & " s");
      end if;
      T_Last := Now;
   end Trace;

   package Str_Vectors is new Ada.Containers.Vectors (Positive, Unbounded_String);

   --  forward declarations (bodies below)
   function Trim_Line (S : String) return String;

   function Ends_With (S : String; Suffix : String) return Boolean is
   begin
      return S'Length >= Suffix'Length
        and then S (S'Last - Suffix'Length + 1 .. S'Last) = Suffix;
   end Ends_With;

   --  The first "# " heading line of a markdown file, or "".
   function First_Heading (Text : String) return String is
      Start : Natural := Text'First;
      I     : Natural;
   begin
      loop
         I := Ada.Strings.Fixed.Index
           (Text (Start .. Text'Last), String'(1 => ASCII.LF));
         declare
            Line : constant String :=
              (if I = 0 then Text (Start .. Text'Last)
               else Text (Start .. I - 1));
         begin
            if Line'Length >= 2
              and then Line (Line'First) = '#'
              and then Line (Line'First + 1) = ' '
            then
               return Line;
            end if;
         end;
         exit when I = 0;
         Start := I + 1;
      end loop;
      return "";
   end First_Heading;

   --  Read filemap.txt: UUID:filename lines, # comments, blank lines skipped.
   function Read_Filemap (Path : String) return Emit.File_Maps.Map is
      M : Emit.File_Maps.Map;
   begin
      if Path = "" or else not Ada.Directories.Exists (Path) then
         return M;
      end if;
      declare
         Text  : constant String := Files.Read (Path);
         Start : Natural := Text'First;
         I     : Natural;
      begin
         loop
            I := Ada.Strings.Fixed.Index
              (Text (Start .. Text'Last), String'(1 => ASCII.LF));
            declare
               Line : constant String :=
                 (if I = 0 then Text (Start .. Text'Last)
                  else Text (Start .. I - 1));
               S    : constant String := Trim_Line (Line);
               Colon : Natural;
            begin
               if S /= "" and then S (S'First) /= '#' then
                  Colon := Ada.Strings.Fixed.Index (S, ":");
                  if Colon /= 0 then
                     M.Insert
                       (Outline.Canonical_Id (S (S'First .. Colon - 1)), S (Colon + 1 .. S'Last));
                  end if;
               end if;
            end;
            exit when I = 0;
            Start := I + 1;
         end loop;
      end;
      return M;
   end Read_Filemap;

   function Trim_Line (S : String) return String is
      First : Natural := S'First;
      Last  : Natural := S'Last;
   begin
      while First <= Last
        and then (S (First) = ' ' or else S (First) = ASCII.HT
                  or else S (First) = ASCII.CR)
      loop
         First := First + 1;
      end loop;
      while Last >= First
        and then (S (Last) = ' ' or else S (Last) = ASCII.HT
                  or else S (Last) = ASCII.CR)
      loop
         Last := Last - 1;
      end loop;
      if First > Last then
         return "";
      end if;
      return S (First .. Last);
   end Trim_Line;

   --  Sorted list of the .md files directly in Src_Dir.
   function List_Md (Src_Dir : String) return Str_Vectors.Vector is
      V : Str_Vectors.Vector;
      use Ada.Directories;
      Search : Search_Type;
      Ent    : Directory_Entry_Type;
   begin
      Start_Search (Search, Src_Dir, "");
      while More_Entries (Search) loop
         Get_Next_Entry (Search, Ent);
         declare
            Name : constant String := Simple_Name (Ent);
         begin
            if Ends_With (Name, ".md")
              and then Kind (Ent) = Ordinary_File
            then
               V.Append (To_Unbounded_String (Name));
            end if;
         end;
      end loop;
      End_Search (Search);

      --  sorted by name (an ordered set: the names of tens of thousands of files are not insertion-sorted)
      declare
         Sorted : Materialize.Str_Sets.Set;
      begin
         for N of V loop
            Sorted.Include (To_String (N));
         end loop;
         V.Clear;
         for N of Sorted loop
            V.Append (To_Unbounded_String (N));
         end loop;
      end;
      return V;
   end List_Md;

   --  token → filename: filemap entries first, heading matching as fallback.
   function Build_File_Map
     (O : Outline.Outline_Type; Src_Dir : String;
      Filemap : Emit.File_Maps.Map) return Emit.File_Maps.Map is
      Token_To_File : Emit.File_Maps.Map;
   begin
      --  filemap path: uuid → filename, so map each row's token by its uuid.
      if not Filemap.Is_Empty then
         for I in 1 .. Natural (O.Rows.Length) loop
            declare
               E : Outline.Row renames O.Rows (I);
            begin
               if Filemap.Contains (To_String (E.Uuid)) then
                  Token_To_File.Include
                    (To_String (E.Token), Filemap.Element (To_String (E.Uuid)));
               end if;
            end;
         end loop;
      end if;

      --  fallback: heading matching when no filemap produced anything.
      if Token_To_File.Is_Empty then
         for Fname of List_Md (Src_Dir) loop
            declare
               Heading : constant String :=
                 First_Heading (Files.Read (Ada.Directories.Compose (Src_Dir, To_String (Fname))));
               Matched : Unbounded_String := Null_Unbounded_String;
            begin
               --  the tokens written in the heading (x:idNNNNN, the id read to its last digit), each looked up in the
               --  outline: one lookup per token, not a pass over the outline per file
               for I in Heading'First + 1 .. Heading'Last loop
                  if Heading (I) = ':' and then I + 6 <= Heading'Last and then Heading (I + 1 .. I + 2) = "id"
                    and then Heading (I + 3) in '0' .. '9'
                  then
                     declare
                        J : Natural := I + 3;
                     begin
                        while J <= Heading'Last and then Heading (J) in '0' .. '9' loop
                           J := J + 1;
                        end loop;
                        declare
                           Id  : constant String := Heading (I + 1 .. J - 1);
                           Tok : constant String := Heading (I - 1) & ":" & Id;
                        begin
                           if O.By_Uuid.Contains (Id)
                             and then To_String (O.Rows (O.By_Uuid.Element (Id)).Token) = Tok
                           then
                              if Length (Matched) /= 0 and then To_String (Matched) /= Tok then
                                 raise Build_Error with
                                   "file '" & To_String (Fname) & "': heading matches both "
                                   & To_String (Matched) & " and " & Tok;
                              end if;
                              Matched := To_Unbounded_String (Tok);
                           end if;
                        end;
                     end;
                  end if;
               end loop;
               if Length (Matched) /= 0 then
                  if Token_To_File.Contains (To_String (Matched)) then
                     raise Build_Error with
                       "outline token " & To_String (Matched) & " claimed by both '"
                       & Token_To_File.Element (To_String (Matched)) & "' and '"
                       & To_String (Fname) & "'";
                  end if;
                  Token_To_File.Insert (To_String (Matched), To_String (Fname));
               end if;
            end;
         end loop;
      end if;

      return Token_To_File;
   end Build_File_Map;

   --  Resolve a filemap filename to a source path: Src_Dir-relative when it
   --  carries no directory component, otherwise as-is (already a path).
   function Resolve_Path (Src_Dir : String; Fname : String) return String is
   begin
      return (if Ada.Strings.Fixed.Index (Fname, "/") = 0
              then Ada.Directories.Compose (Src_Dir, Fname)
              else Fname);
   end Resolve_Path;

   --  The documents in outline row order, each file once, under the first entry that names it (a section or a
   --  figure never does): the work list the render, the check and the readme all walk.  Volume (a uuid) keeps the
   --  entries of that volume only.
   function Document_List
     (O : Outline.Outline_Type; FM : Emit.File_Maps.Map; Volume : String := "") return Document_Vectors.Vector is
      Seen   : Emit.File_Maps.Map;   -- (ab)used as a set: filename → ""
      Result : Document_Vectors.Vector;
   begin
      for I in 1 .. Natural (O.Rows.Length) loop
         declare
            E : Outline.Row renames O.Rows (I);
         begin
            if E.K in Outline.Section | Outline.Figure then
               null;
            elsif Volume /= "" and then To_String (E.Volume) /= Volume then
               null;
            elsif not FM.Contains (To_String (E.Token)) then
               null;
            elsif Seen.Contains (FM.Element (To_String (E.Token))) then
               null;
            else
               declare
                  Fname : constant String := FM.Element (To_String (E.Token));
               begin
                  Seen.Insert (Fname, "");
                  Result.Append (Document'(File => To_Unbounded_String (Fname), Row => E));
               end;
            end if;
         end;
      end loop;
      return Result;
   end Document_List;

   --  The ordered, deduplicated list of non-.typ filenames, in outline row order.
   function Ordered_Files
     (O : Outline.Outline_Type; FM : Emit.File_Maps.Map; Volume : String := "") return Str_Vectors.Vector is
      Result : Str_Vectors.Vector;
   begin
      for D of Document_List (O, FM, Volume) loop
         if not Ends_With (To_String (D.File), ".typ") then
            Result.Append (D.File);
         end if;
      end loop;
      return Result;
   end Ordered_Files;

   --  The uuids of the outline entries that a file is the text of (the parents of its sections), for every file
   --  of the filemap at once: one pass over the outline (a lookup for each of tens of thousands of files would
   --  be a pass each).
   package Unit_Maps is new Ada.Containers.Indefinite_Ordered_Maps (String, Materialize.Str_Sets.Set, "<", Materialize.Str_Sets."=");

   function Unit_Map_Of (O : Outline.Outline_Type; FM : Emit.File_Maps.Map) return Unit_Maps.Map is
      M : Unit_Maps.Map;
   begin
      for E of O.Rows loop
         if E.K not in Outline.Section | Outline.Figure and then FM.Contains (To_String (E.Token)) then
            declare
               F   : constant String := FM.Element (To_String (E.Token));
               Cur : constant Unit_Maps.Cursor := M.Find (F);
            begin
               if Unit_Maps.Has_Element (Cur) then
                  M.Reference (Cur).Include (To_String (E.Uuid));
               else
                  declare
                     S : Materialize.Str_Sets.Set;
                  begin
                     S.Include (To_String (E.Uuid));
                     M.Insert (F, S);
                  end;
               end if;
            end;
         end if;
      end loop;
      return M;
   end Unit_Map_Of;

   function Units_Of (UM : Unit_Maps.Map; Fname : String) return Materialize.Str_Sets.Set is
      Empty : Materialize.Str_Sets.Set;
   begin
      return (if UM.Contains (Fname) then UM.Element (Fname) else Empty);
   end Units_Of;

   --  .md files in Src_Dir that no outline token maps to.
   --  the chapter of this file has its row begun with "#"
   function Is_Left_Out (Src_Dir, Fname : String; O : Outline.Outline_Type) return Boolean is
   begin
      if O.Excluded.Is_Empty then
         return False;
      end if;
      declare
         Text : constant String := Files.Read (Ada.Directories.Compose (Src_Dir, Fname));
      begin
         return Materialize.Without_Excluded (Text, O, False) /= Text
           and then Ada.Strings.Fixed.Index (Materialize.Without_Excluded (Text, O, False), "[[") = 0;
      end;
   end Is_Left_Out;

   function Compute_Unmatched
     (Src_Dir : String; FM : Emit.File_Maps.Map;
      O : Outline.Outline_Type := Outline.Outline_Type'(others => <>); Volume : String := "")
      return Str_Vectors.Vector is
      Mapped : Emit.File_Maps.Map;   -- (ab)used as a set: filename → ""
      Result : Str_Vectors.Vector;
   begin
      if Volume = "" then
         for Cur in FM.Iterate loop
            Mapped.Include (Emit.File_Maps.Element (Cur), "");
         end loop;
      else
         for E of O.Rows loop
            if To_String (E.Volume) = Volume and then FM.Contains (To_String (E.Token)) then
               Mapped.Include (FM.Element (To_String (E.Token)), "");
            end if;
         end loop;
      end if;
      for Fname of List_Md (Src_Dir) loop
         if not Mapped.Contains (To_String (Fname))
           and then not Is_Left_Out (Src_Dir, To_String (Fname), O)
         then
            Result.Append (Fname);
         end if;
      end loop;
      return Result;
   end Compute_Unmatched;

   --  True when S is a bare UUID: "id" followed by exactly five digits.
   function Is_Id_Uuid (S : String) return Boolean is
   begin
      return S'Length in 7 .. 11
        and then S (S'First) = 'i'
        and then S (S'First + 1) = 'd'
        and then (for all K in S'First + 2 .. S'Last => S (K) in '0' .. '9');
   end Is_Id_Uuid;

   --  Register [[anchor:ID]] tokens so [[page:ID]] can validate against them,
   --  matching render.py's register_anchors checks: a well-formed idNNNNN that
   --  neither collides with an outline entry nor repeats another anchor.  Volume is the volume the file is in.
   procedure Register_Anchors
     (R : in out Tokens.Resolver; Src_Path : String; Text : String;
      Literal_Code : Boolean := False; Volume : String := "") is
   begin
      --  most files have no anchor at all
      if Ada.Strings.Fixed.Index (Text, "anchor:") = 0 then
         return;
      end if;
      for Sg of Materialize.Scan (Text, Literal_Code, Want_Text => False) loop
         if Sg.Is_Token then
            declare
               B : constant String :=
                 Ada.Strings.Fixed.Trim (To_String (Sg.Text), Ada.Strings.Both);
            begin
               if B'Length >= 7 and then B (B'First .. B'First + 6) = "anchor:" then
                  declare
                     Aid : constant String := Outline.Canonical_Id
                       (Ada.Strings.Fixed.Trim (B (B'First + 7 .. B'Last), Ada.Strings.Both));
                  begin
                     if not Is_Id_Uuid (Aid) then
                        raise Build_Error with
                          Src_Path & ": bad anchor id '" & Aid &
                          "' — expected idNNNNN";
                     end if;
                     if R.O.By_Uuid.Contains (Aid) then
                        raise Build_Error with
                          Src_Path & ": anchor id " & Aid &
                          " collides with an outline entry";
                     end if;
                     if R.Anchor_Ids.Contains (Aid) then
                        raise Build_Error with
                          Src_Path & ": duplicate anchor id " & Aid;
                     end if;
                     R.Anchor_Ids.Insert (Aid);
                     R.Anchor_Vol.Include (Aid, Volume);
                  end;
               end if;
            end;
         end if;
      end loop;
   exception
      when E : Materialize.Text_Error =>
         raise Build_Error with Src_Path & ": " & Ada.Exceptions.Exception_Message (E);
   end Register_Anchors;

   --  the page maps: <Pages_Dir>/<slug>.pages.csv of each volume, "id,page" lines
   procedure Load_Page_Maps (R : in out Tokens.Resolver; Pages_Dir : String; Volumes : Volume_Vectors.Vector) is
   begin
      for V of Volumes loop
         declare
            Path : constant String := Ada.Directories.Compose (Pages_Dir, To_String (V.Slug) & ".pages.csv");
         begin
            if Ada.Directories.Exists (Path) then
               declare
                  Text  : constant String := Files.Read (Path);
                  Start : Natural := Text'First;
               begin
                  while Start <= Text'Last loop
                     declare
                        E : constant Natural :=
                          Ada.Strings.Fixed.Index (Text (Start .. Text'Last), String'(1 => ASCII.LF));
                        Last : constant Natural := (if E = 0 then Text'Last else E - 1);
                        Comma : constant Natural := Ada.Strings.Fixed.Index (Text (Start .. Last), ",");
                     begin
                        if Comma /= 0 then
                           R.Page_Map.Include
                             (Text (Start .. Comma - 1), Trim_Line (Text (Comma + 1 .. Last)));
                        end if;
                        exit when E = 0;
                        Start := E + 1;
                     end;
                  end loop;
               end;
            end if;
         end;
      end loop;
   end Load_Page_Maps;

   --  `typst query` prints a JSON array of [id, page] pairs; the page map is "id,page" lines of the pairs that
   --  have a page.  (The strings are plain idNNNNN and digits, so the quoted strings are taken in order.)
   function Page_Map_Csv (Query_Output : String) return String is
      Result : Unbounded_String;
      Items  : Str_Vectors.Vector;
      P      : Natural := Query_Output'First;
   begin
      while P <= Query_Output'Last loop
         if Query_Output (P) = '"' then
            declare
               Q : constant Natural := Ada.Strings.Fixed.Index (Query_Output (P + 1 .. Query_Output'Last), """");
            begin
               exit when Q = 0;
               Items.Append (To_Unbounded_String (Query_Output (P + 1 .. Q - 1)));
               P := Q + 1;
            end;
         else
            P := P + 1;
         end if;
      end loop;
      for K in 1 .. Natural (Items.Length) / 2 loop
         if Length (Items (2 * K)) > 0 then
            Append (Result, Items (2 * K - 1) & "," & Items (2 * K) & ASCII.LF);
         end if;
      end loop;
      return To_String (Result);
   end Page_Map_Csv;

   --  The pre-scan of a set: every volume's files, in the order of the outline, read as they will be rendered;
   --  the index markers, footnotes, citations and bibliography entries are registered in document order (their
   --  places and numbers are what the tokens that print them need, whatever volume they are in).
   procedure Pre_Scan
     (R : in out Tokens.Resolver; O : Outline.Outline_Type; FM : Emit.File_Maps.Map; UM : Unit_Maps.Map;
      Q : Request; Errors : in out Materialize.Error_List; Warnings : in out Materialize.Error_List) is
      Notes : Natural := 0;

      function Scanned (Path, Text : String; Literal_Code : Boolean) return Materialize.Segment_Vectors.Vector is
      begin
         return Materialize.Scan (Text, Literal_Code, Want_Text => False);
      exception
         when E : Materialize.Text_Error =>
            raise Build_Error with Path & ": " & Ada.Exceptions.Exception_Message (E);
      end Scanned;
   begin
      R.Notes_Per_Volume := Q.Notes_Per_Volume;
      R.Cite_Numbered := Q.Cite_Numbered;
      if Length (Q.Cf_Label) > 0 then
         R.Cf_Label := Q.Cf_Label;
      end if;
      if Length (Q.Page_Word) > 0 then
         R.Page_Word := Q.Page_Word;
      end if;
      R.Xref_Auto := Q.Xref_Pages;
      for V of Q.Volumes loop
         for Fname of Ordered_Files (O, FM, To_String (V.Uuid)) loop
            declare
               Path  : constant String := Resolve_Path (To_String (V.Src_Dir), To_String (Fname));
               Units : constant Materialize.Str_Sets.Set := Units_Of (UM, To_String (Fname));
               Unit  : Unbounded_String;
               Best  : Natural := Natural'Last;
               Section : Unbounded_String;
            begin
               if Ada.Directories.Exists (Path) then
                  for U of Units loop
                     if O.By_Uuid.Contains (U) and then Natural (O.By_Uuid.Element (U)) < Best then
                        Best := Natural (O.By_Uuid.Element (U));
                        Unit := To_Unbounded_String (U);
                     end if;
                  end loop;
                  declare
                     Dummy_E, Dummy_W : Materialize.Error_List;
                     Src  : constant Unbounded_String := Materialize.Source_Text (R, Path, Units, Q.Opts, Dummy_E, Dummy_W);
                     Text : String renames Files.Chars (Src) (1 .. Length (Src));
                  begin
                     for Sg of Scanned (Path, Text, Q.Opts.Literal_Code) loop
                        if Sg.Is_Token then
                           declare
                              B : constant String := Ada.Strings.Fixed.Trim (To_String (Sg.Text), Ada.Strings.Both);
                           begin
                              if Sg.Heading and then B'Length > 2 and then B (B'First .. B'First + 1) = "s:" then
                                 declare
                                    Rest : constant String := B (B'First + 2 .. B'Last);
                                    Pipe : constant Natural := Ada.Strings.Fixed.Index (Rest, "|");
                                    U    : constant String := Outline.Canonical_Id (Ada.Strings.Fixed.Trim
                                      ((if Pipe = 0 then Rest else Rest (Rest'First .. Pipe - 1)), Ada.Strings.Both));
                                 begin
                                    if O.By_Uuid.Contains (U) then
                                       Section := To_Unbounded_String (U);
                                    end if;
                                 end;
                              end if;
                              begin
                                 Tokens.Register_Token
                                   (R, B, To_String (V.Uuid), To_String (Unit), To_String (Section), Path,
                                    Sg.Line, Sg.Col);
                              exception
                                 when E : Tokens.Tokens_Error =>
                                    Errors.Append
                                      (To_Unbounded_String
                                         (Path & ":" & Ada.Strings.Fixed.Trim (Natural'Image (Sg.Line), Ada.Strings.Left)
                                          & ": " & Ada.Exceptions.Exception_Message (E)));
                              end;
                           end;
                        end if;
                     end loop;
                  end;
               end if;
            end;
         end loop;
      end loop;
      Tokens.Finish_Pre_Scan (R);
      for Oc of R.Occs loop
         if Oc.Kind = Tokens.Occ_Note then
            Notes := Notes + 1;
         end if;
      end loop;
      if Notes > 0 and then not R.Seen_Notes_Token then
         Warnings.Append (To_Unbounded_String
           ("there are footnotes but no [[notes]] token anywhere: the notes are not printed (put [[notes]] in the notes volume)"));
      end if;
      if not R.Bib.Is_Empty and then not R.Seen_Refs_Token then
         Warnings.Append (To_Unbounded_String
           ("there is a bibliography but no [[references]] token anywhere: it is not printed"));
      end if;
   end Pre_Scan;

   procedure Prepare
     (Q : Request; O : out Outline.Outline_Type; R : out Tokens.Resolver; FM : out Emit.File_Maps.Map);

   --  The entries the chapters' text declares (an id with no row, where a heading has its) take their places in the outline: each one is numbered as
   --  if its row stood after the entry whose heading it follows in the text.  Targets says what a [[ref:...]] can
   --  link to (and in which file), Cited what some [[ref:...]] does cite.
   procedure Declare_Names
     (Outline_Path : String; O : in out Outline.Outline_Type; FM : Emit.File_Maps.Map; Src_Dir : String;
      Volumes : Volume_Vectors.Vector; Literal_Code : Boolean;
      Targets : out Tokens.Str_Maps.Map; Cited : out Tokens.Str_Sets.Set)
   is
      UM      : constant Unit_Maps.Map := Unit_Map_Of (O, FM);
      Inserts : Outline.Declared_Maps.Map;
      Seen    : Tokens.Str_Maps.Map;          -- name -> where it was declared

      function Dir_Of (Volume : String) return String is
      begin
         for V of Volumes loop
            if To_String (V.Uuid) = Volume and then Length (V.Src_Dir) > 0 then
               return To_String (V.Src_Dir);
            end if;
         end loop;
         return Src_Dir;
      end Dir_Of;

      procedure One (Fname, Path, Unit : String; Units : Materialize.Str_Sets.Set) is
         Text    : constant String := Materialize.Without_Excluded (Files.Read (Path), O, Literal_Code);
         --  in a set each volume is written to a directory of its own, named by its slug
         function Slug return String is
         begin
            for V of Volumes loop
               if O.By_Uuid.Contains (Unit) and then V.Uuid = O.Rows (O.By_Uuid.Element (Unit)).Volume
                 and then Length (V.Slug) > 0
               then
                  return To_String (V.Slug) & "/";
               end if;
            end loop;
            return "";
         end Slug;
         Simple  : constant String := Slug & Ada.Directories.Simple_Name (Fname);
         --  the rows the next named section and the next named figure follow
         Sec_At, Fig_At : Unbounded_String := To_Unbounded_String (Unit);
         Listed  : Materialize.Str_Sets.Set;
         Declared_Here : Boolean := False;

         procedure File_Under (Key : Unbounded_String; D : Outline.Declared) is
            K : constant String := To_String (Key);
         begin
            if not Inserts.Contains (K) then
               Inserts.Insert (K, Outline.Declared_Vectors.Empty_Vector);
            end if;
            Inserts (K).Append (D);
         end File_Under;
      begin
         Targets.Include (Unit, Simple);
         if Ada.Strings.Fixed.Index (Text, "[[") = 0 then
            return;
         end if;
         if Ada.Strings.Fixed.Index (Text, "ref:") > 0 then
            for Sg of Materialize.Scan (Text, Literal_Code, Want_Text => False) loop
               if Sg.Is_Token then
                  declare
                     B    : constant String := Ada.Strings.Fixed.Trim (To_String (Sg.Text), Ada.Strings.Both);
                     Pipe : constant Natural := Ada.Strings.Fixed.Index (B, "|");
                  begin
                     if B'Length > 2 and then B (B'First .. B'First + 1) = "r:" then
                        Cited.Include (Outline.Canonical_Id
                          (Ada.Strings.Fixed.Trim (B (B'First + 2 .. (if Pipe = 0 then B'Last else Pipe - 1)), Ada.Strings.Both)));
                     end if;
                  end;
               end if;
            end loop;
         end if;
         for It of Materialize.Items_Of (Text, Literal_Code) loop
            declare
               Id    : constant String := To_String (It.Id);
               Where : constant String := Path & ":" & Ada.Strings.Fixed.Trim (Positive'Image (It.Line), Ada.Strings.Left);
            begin
               if Materialize.Declares (It) and then not O.By_Uuid.Contains (Id) and then Is_Id_Uuid (Id) then
                  if Seen.Contains (Id) then
                     raise Build_Error with Where & ": " & Id & " is declared twice (also at " & Seen.Element (Id) & ")";
                  end if;
                  Seen.Insert (Id, Where);
                  Targets.Include (Id, Simple);
                  Declared_Here := True;
                  File_Under
                    ((if It.Head = 'f' then Fig_At else Sec_At),
                     (Written => It.Written, Figure => It.Head = 'f',
                      Depth   => (if It.Digit > 0 then It.Digit elsif It.Level >= 2 then It.Level - 1 else 2),
                      In_Toc  => It.Level > 0,
                      Count   => It.Count,
                      Where   => To_Unbounded_String (Where)));
               elsif O.By_Uuid.Contains (Id) then
                  if Length (It.Count) > 0 and then Materialize.Declares (It) then
                     raise Build_Error with Where & ": " & Id & " has a row in the outline: its number is set there (count:), not by |count:";
                  end if;
                  declare
                     E : constant Outline.Row := O.Rows (O.By_Uuid.Element (Id));
                  begin
                     case E.K is
                        when Outline.Section =>
                           if (It.Level > 1 or else Materialize."=" (It.Place, Materialize.Bold_Lead))
                             and then Units.Contains (To_String (E.Parent))
                           then
                              Sec_At := It.Id;
                              Listed.Include (Id);
                              Targets.Include (Id, Simple);
                           end if;
                        when Outline.Figure =>
                           if It.Place in Materialize.Line_Lead | Materialize.Image_Lead
                             and then Units.Contains (To_String (E.Parent))
                           then
                              Fig_At := It.Id;
                              Targets.Include (Id, Simple);
                           end if;
                        when others =>
                           if It.Level = 1 and then Units.Contains (Id) then
                              Sec_At := It.Id;
                              Fig_At := It.Id;
                              Targets.Include (Id, Simple);
                           end if;
                     end case;
                  end;
               end if;
            end;
         end loop;
         --  where the text numbers things itself, the listed sections have to stand in it, or their numbers would
         --  not follow the order of the text
         if Declared_Here then
            for E of O.Rows loop
               if E.K = Outline.Section and then Units.Contains (To_String (E.Parent))
                 and then not Listed.Contains (To_String (E.Uuid))
               then
                  raise Build_Error with
                    Outline_Path & ":" & Ada.Strings.Fixed.Trim (Natural'Image (E.Line), Ada.Strings.Left) & ": section "
                    & To_String (E.Uuid) & " has no heading in " & Path
                    & ", which declares entries of its own: every s: row of such a chapter needs one";
               end if;
            end loop;
         end if;
      exception
         when Ex : Materialize.Text_Error =>
            raise Build_Error with Path & ": " & Ada.Exceptions.Exception_Message (Ex);
      end One;
      --  A quick look, no parse: a "ref:" anywhere, or a section or figure token whose id has no row
      function Concerned (D : Document) return Boolean is
         Path : constant String := Resolve_Path (Dir_Of (To_String (D.Row.Volume)), To_String (D.File));
      begin
         if Ends_With (To_String (D.File), ".typ") or else not Ada.Directories.Exists (Path) then
            return False;
         end if;
         declare
            Text : constant String := Files.Read (Path);
            I    : Natural := Text'First;
         begin
            if Ada.Strings.Fixed.Index (Text, "ref:") > 0 then
               return True;
            end if;
            while I < Text'Last loop
               I := Ada.Strings.Fixed.Index (Text, "[[", From => I);
               exit when I = 0;
               declare
                  K : Natural := I + 2;
                  F : Natural;
               begin
                  while K <= Text'Last and then Text (K) in ' ' | ASCII.HT loop
                     K := K + 1;
                  end loop;
                  if K < Text'Last and then Text (K) in 's' | 'f' then
                     while K <= Text'Last and then Text (K) in 'a' .. 'z' | '0' .. '9' loop
                        K := K + 1;
                     end loop;
                     if K < Text'Last and then Text (K) = ':' then
                        F := K + 1;
                        K := F;
                        while K <= Text'Last and then Text (K) in 'a' .. 'z' | '0' .. '9' | '-' loop
                           K := K + 1;
                        end loop;
                        declare
                           Id : constant String := Outline.Canonical_Id (Text (F .. K - 1));
                        begin
                           if Is_Id_Uuid (Id) and then not O.By_Uuid.Contains (Id) then
                              return True;
                           end if;
                        end;
                     end if;
                  end if;
               end;
               I := I + 1;
            end loop;
         end;
         return False;
      end Concerned;
   begin
      Targets.Clear;
      Cited.Clear;
      --  a book that neither declares an entry nor cites one by ref: is not read a second time for them
      if not (for some D of Document_List (O, FM) => Concerned (D)) then
         return;
      end if;
      for D of Document_List (O, FM) loop
         declare
            Fname : constant String := To_String (D.File);
            Path  : constant String := Resolve_Path (Dir_Of (To_String (D.Row.Volume)), Fname);
         begin
            if not Ends_With (Fname, ".typ") and then Ada.Directories.Exists (Path) then
               One (Fname, Path, To_String (D.Row.Uuid), Units_Of (UM, Fname));
            end if;
         end;
      end loop;
      if not Inserts.Is_Empty then
         O := Outline.Load (Outline_Path, Inserts);
      end if;
   end Declare_Names;

   --  The titles of the headings in place of the outline's (Titled_Outline says how).
   procedure Sync_Titles
     (O : in out Outline.Outline_Type; FM : Emit.File_Maps.Map; Src_Dir : String;
      Volumes : Volume_Vectors.Vector; Literal_Code : Boolean);

   -- ── the registry: the pre-scan of a set, written once and read by every volume's run ─────────────

   function Esc (S : String) return String is
      B : Unbounded_String;
   begin
      for C of S loop
         if C = '\' then Append (B, "\\");
         elsif C = ASCII.HT then Append (B, "\t");
         elsif C = ASCII.LF then Append (B, "\n");
         elsif C = ASCII.CR then Append (B, "\r");
         else Append (B, C);
         end if;
      end loop;
      return To_String (B);
   end Esc;

   function Unesc (S : String) return String is
      B : Unbounded_String;
      I : Natural := S'First;
   begin
      while I <= S'Last loop
         if S (I) = '\' and then I < S'Last then
            I := I + 1;
            Append (B, (case S (I) is when 't' => ASCII.HT, when 'n' => ASCII.LF, when 'r' => ASCII.CR, when others => S (I)));
         else
            Append (B, S (I));
         end if;
         I := I + 1;
      end loop;
      return To_String (B);
   end Unesc;

   procedure Write_Registry (R : Tokens.Resolver; Path : String) is
      B : Unbounded_String;
      HT : constant Character := ASCII.HT;
   begin
      for Cur in R.Anchor_Vol.Iterate loop
         Append (B, "A" & HT & Tokens.Str_Maps.Key (Cur) & HT & Tokens.Str_Maps.Element (Cur) & ASCII.LF);
      end loop;
      for O of R.Occs loop
         Append (B, "O" & HT & Tokens.Occ_Kind'Image (O.Kind) & HT & To_String (O.Id) & HT & To_String (O.Volume) & HT
                 & To_String (O.Unit) & HT & To_String (O.Section) & HT & Natural'Image (O.Number) & HT
                 & Esc (To_String (O.Text)) & HT & Esc (To_String (O.Flags)) & ASCII.LF);
      end loop;
      for Cur in R.Bib.Iterate loop
         declare
            E : constant Tokens.Bib_Entry := Tokens.Bib_Maps.Element (Cur);
         begin
            Append (B, "B" & HT & Esc (To_String (E.Key)) & HT & Esc (To_String (E.Author)) & HT & Esc (To_String (E.Title))
                    & HT & Esc (To_String (E.Year)) & HT & Esc (To_String (E.Place)) & HT & Esc (To_String (E.Publisher))
                    & HT & Esc (To_String (E.Address)) & HT & Esc (To_String (E.Note)) & ASCII.LF);
         end;
      end loop;
      for E of R.O.Rows loop
         if E.K = Outline.Volume then
            Append (B, "V" & HT & Esc (To_String (E.Uuid)) & HT & Esc (To_String (E.Title)) & HT & Esc (Outline.Display (E)) & ASCII.LF);
         end if;
      end loop;
      Append (B, "S" & HT & Boolean'Image (R.Seen_Notes_Token) & HT & Boolean'Image (R.Seen_Refs_Token) & ASCII.LF);
      Files.Write (Path, To_String (B));
   end Write_Registry;

   procedure Load_Registry (R : in out Tokens.Resolver; Path : String) is
      Text  : constant String := Files.Read (Path);
      Start : Natural := Text'First;
   begin
      while Start <= Text'Last loop
         declare
            E : constant Natural := Ada.Strings.Fixed.Index (Text (Start .. Text'Last), String'(1 => ASCII.LF));
            Last : constant Natural := (if E = 0 then Text'Last else E - 1);
            Fields : Str_Vectors.Vector;
            F0 : Natural := Start;
         begin
            for I in Start .. Last loop
               if Text (I) = ASCII.HT then
                  Fields.Append (To_Unbounded_String (Text (F0 .. I - 1)));
                  F0 := I + 1;
               end if;
            end loop;
            Fields.Append (To_Unbounded_String (Text (F0 .. Last)));
            declare
               function F (K : Positive) return String is (To_String (Fields (K)));
            begin
               if F (1) = "A" then
                  R.Anchor_Ids.Include (F (2));
                  R.Anchor_Vol.Include (F (2), F (3));
               elsif F (1) = "O" then
                  declare
                     Oc : constant Tokens.Occurrence :=
                       (Kind => Tokens.Occ_Kind'Value (F (2)), Id => Fields (3), Volume => Fields (4), Unit => Fields (5),
                        Section => Fields (6), Number => Natural'Value (F (7)),
                        Text => To_Unbounded_String (Unesc (F (8))), Flags => To_Unbounded_String (Unesc (F (9))));
                  begin
                     R.Occs.Append (Oc);
                     R.Occ_By_Id.Include (To_String (Oc.Id), Positive (R.Occs.Length));
                  end;
               elsif F (1) = "B" then
                  declare
                     En : Tokens.Bib_Entry;
                  begin
                     En.Key := To_Unbounded_String (Unesc (F (2)));
                     En.Author := To_Unbounded_String (Unesc (F (3)));
                     En.Title := To_Unbounded_String (Unesc (F (4)));
                     En.Year := To_Unbounded_String (Unesc (F (5)));
                     En.Place := To_Unbounded_String (Unesc (F (6)));
                     En.Publisher := To_Unbounded_String (Unesc (F (7)));
                     En.Address := To_Unbounded_String (Unesc (F (8)));
                     En.Note := To_Unbounded_String (Unesc (F (9)));
                     R.Bib.Insert (To_String (En.Key), En);
                  end;
               elsif F (1) = "S" then
                  R.Seen_Notes_Token := Boolean'Value (F (2));
                  R.Seen_Refs_Token := Boolean'Value (F (3));
               end if;
            end;
            exit when E = 0;
            Start := E + 1;
         end;
      end loop;
      Tokens.Finish_Pre_Scan (R);
   end Load_Registry;

   --  every volume's anchors ([[anchor:id]]), for the references from other volumes
   procedure Register_All_Anchors
     (R : in out Tokens.Resolver; O : Outline.Outline_Type; FM : Emit.File_Maps.Map; Q : Request) is
   begin
      for V of Q.Volumes loop
         for Fname of Ordered_Files (O, FM, To_String (V.Uuid)) loop
            declare
               Path : constant String := Resolve_Path (To_String (V.Src_Dir), To_String (Fname));
            begin
               if Ada.Directories.Exists (Path) then
                  Register_Anchors (R, Path, Materialize.Without_Excluded (Files.Read (Path), R.O, Q.Opts.Literal_Code),
                                    Q.Opts.Literal_Code, To_String (V.Uuid));
               end if;
            end;
         end loop;
      end loop;
   end Register_All_Anchors;

   function Registry_Volumes (Path : String) return Volume_Vectors.Vector is
      V     : Volume_Vectors.Vector;
      Text  : constant String := Files.Read (Path);
      Start : Natural := Text'First;
   begin
      while Start <= Text'Last loop
         declare
            E    : constant Natural := Ada.Strings.Fixed.Index (Text (Start .. Text'Last), String'(1 => ASCII.LF));
            Last : constant Natural := (if E = 0 then Text'Last else E - 1);
         begin
            if Last > Start and then Text (Start) = 'V' and then Text (Start + 1) = ASCII.HT then
               declare
                  F : Str_Vectors.Vector;
                  F0 : Natural := Start + 2;
               begin
                  for I in Start + 2 .. Last loop
                     if Text (I) = ASCII.HT then
                        F.Append (To_Unbounded_String (Text (F0 .. I - 1)));
                        F0 := I + 1;
                     end if;
                  end loop;
                  F.Append (To_Unbounded_String (Text (F0 .. Last)));
                  if Natural (F.Length) = 3 then
                     V.Append (Volume_Source'(Uuid => To_Unbounded_String (Unesc (To_String (F (1)))),
                                              Src_Dir => Null_Unbounded_String, Slug => Null_Unbounded_String,
                                              Title => To_Unbounded_String (Unesc (To_String (F (2)))),
                                              Label => To_Unbounded_String (Unesc (To_String (F (3))))));
                  end if;
               end;
            end if;
            exit when E = 0;
            Start := E + 1;
         end;
      end loop;
      return V;
   end Registry_Volumes;

   function Has_Registry (Q : Request) return Boolean is
   begin
      return Length (Q.Registry_Path) > 0 and then Ada.Directories.Exists (To_String (Q.Registry_Path));
   end Has_Registry;

   procedure Make_Registry
     (Q : Request; Path : String;
      Errors : in out Materialize.Error_List; Warnings : in out Materialize.Error_List) is
      O  : Outline.Outline_Type;
      R  : Tokens.Resolver;
      FM : Emit.File_Maps.Map;
      UM : Unit_Maps.Map;
      Q2 : Request := Q;
   begin
      Q2.Registry_Path := Null_Unbounded_String;
      Prepare (Q2, O, R, FM);
      UM := Unit_Map_Of (O, FM);
      Register_All_Anchors (R, O, FM, Q2);
      Pre_Scan (R, O, FM, UM, Q2, Errors, Warnings);
      Ada.Directories.Create_Path (Ada.Directories.Containing_Directory (Path));
      Write_Registry (R, Path);
   end Make_Registry;

   -- ── Render ───────────────────────────────────────────────────────────────

   function Src_Of (Q : Request; Volume : String) return String is
   begin
      for V of Q.Volumes loop
         if To_String (V.Uuid) = Volume then
            return To_String (V.Src_Dir);
         end if;
      end loop;
      return To_String (Q.Src_Dir);
   end Src_Of;

   --  Parse the outline and, for a set of volumes, make sure each volume's sources are named.
   procedure Prepare
     (Q : Request; O : out Outline.Outline_Type; R : out Tokens.Resolver; FM : out Emit.File_Maps.Map) is
   begin
      if not Ada.Directories.Exists (To_String (Q.Outline_Path)) then
         raise Build_Error with "missing " & To_String (Q.Outline_Path) & " (the outline is required)";
      end if;
      O := Outline.Load (To_String (Q.Outline_Path));
      R.O := O;
      R.Current_Vol := Q.Volume;
      for V of Q.Volumes loop
         if V.Uuid = Q.Volume then
            R.Vol_Dir := V.Slug;
         end if;
      end loop;
      R.Plain := Q.Opts.Markdown_Only;
      R.Pages := (if Q.Opts.Markdown_Only then Tokens.Plain_Pages else Tokens.Typst_Pages);
      --  The settings of the set block.  Here, and not only in Pre_Scan, because a volume that is rendered from
      --  the registry never runs Pre_Scan: without these lines cite-style and notes-numbering were ignored there.
      R.Notes_Per_Volume := Q.Notes_Per_Volume;
      R.Cite_Numbered := Q.Cite_Numbered;
      if Length (Q.Cf_Label) > 0 then
         R.Cf_Label := Q.Cf_Label;
      end if;
      if Length (Q.Page_Word) > 0 then
         R.Page_Word := Q.Page_Word;
      end if;
      R.Xref_Auto := Q.Xref_Pages;
      if O.Has_Volumes then
         if Natural (Q.Volumes.Length) = 0 then
            raise Build_Error with
              "the outline has volumes: book.conf must have a volumes block that names each volume (its slug and src)";
         end if;
         for E of O.Rows loop
            if E.K = Outline.Volume then
               declare
                  Found : Boolean := False;
               begin
                  for V of Q.Volumes loop
                     if V.Uuid = E.Uuid then
                        Found := True;
                     end if;
                  end loop;
                  if not Found then
                     raise Build_Error with
                       "volume " & To_String (E.Uuid) & " (" & To_String (E.Title) & ") is not described in the volumes block of book.conf";
                  end if;
               end;
            end if;
         end loop;
         if Length (Q.Filemap_Path) = 0 or else not Ada.Directories.Exists (To_String (Q.Filemap_Path)) then
            raise Build_Error with "the outline has volumes: a filemap is required (one for the whole set)";
         end if;
         Load_Page_Maps (R, To_String (Q.Pages_Dir), Q.Volumes);
      elsif Length (Q.Volume) > 0 then
         raise Build_Error with "the outline has no volumes";
      elsif Q.Opts.Markdown_Only then
         --  a plain copy of a book without volumes has no page map of its own either
         declare
            One : Volume_Vectors.Vector;
         begin
            One.Append (Volume_Source'(Uuid => Null_Unbounded_String, Src_Dir => Q.Src_Dir,
                                       Slug => Null_Unbounded_String, Title => Null_Unbounded_String,
                                       Label => Null_Unbounded_String));
            Load_Page_Maps (R, To_String (Q.Pages_Dir), One);
         end;
      end if;
      FM := Build_File_Map (O, Src_Of (Q, To_String (Q.Volume)), Read_Filemap (To_String (Q.Filemap_Path)));
      Declare_Names (To_String (Q.Outline_Path), O, FM, Src_Of (Q, To_String (Q.Volume)), Q.Volumes,
                     Q.Opts.Literal_Code, R.Targets, R.Cited);
      Sync_Titles (O, FM, Src_Of (Q, To_String (Q.Volume)), Q.Volumes, Q.Opts.Literal_Code);
      R.O := O;
   end Prepare;

   --  The title an entry's heading gives it: the heading without the entry's own token, which stands at its start
   --  or its end, markers (ix, fn, cite, anchor, bib) left out and references written as their designations.
   --  "" when the heading has no such token or nothing beside it.
   function Heading_Title
     (O : Outline.Outline_Type; Segs : Materialize.Segment_Vectors.Vector; At_Seg : Positive) return String is

      --  "Title", "": Title, ": Title", "Title —": the punctuation that joins a token to a title goes with it
      function Trimmed (S : String; Leading : Boolean) return String is
         F : Natural := S'First;
         L : Natural := S'Last;
         Em : constant String := Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#94#);
         En : constant String := Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#93#);
      begin
         loop
            while F <= L and then S (F) in ' ' | ASCII.HT loop
               F := F + 1;
            end loop;
            while L >= F and then S (L) in ' ' | ASCII.HT loop
               L := L - 1;
            end loop;
            exit when F > L;
            if Leading and then S (F) in ':' | '.' | '|' | '-' and then F < L and then S (F + 1) = ' ' then
               F := F + 1;
            elsif Leading and then F + 2 <= L and then (S (F .. F + 2) = Em or else S (F .. F + 2) = En) then
               F := F + 3;
            elsif not Leading and then S (L) in ':' | '|' | '-' and then L > F and then S (L - 1) = ' ' then
               L := L - 1;
            elsif not Leading and then L - 2 >= F and then (S (L - 2 .. L) = Em or else S (L - 2 .. L) = En) then
               L := L - 3;
            else
               exit;
            end if;
         end loop;
         return S (F .. L);
      end Trimmed;

      --  a part of the title: the segments First .. Last
      function Text_Of (First, Last : Natural) return String is
         Acc : Unbounded_String;
      begin
         for K in First .. Last loop
            declare
               Sg : constant Materialize.Segment := Segs (K);
               B  : constant String := Ada.Strings.Fixed.Trim (To_String (Sg.Text), Ada.Strings.Both);
               Colon : constant Natural := Ada.Strings.Fixed.Index (B, ":");
               Pipe  : constant Natural := Ada.Strings.Fixed.Index (B, "|");
            begin
               if not Sg.Is_Token then
                  Append (Acc, Sg.Text);
               elsif Colon > B'First and then B (B'First) in 'c' | 'p' | 'd' | 'n' | 'u' | 's' | 'v' | 'f' | 'r'
                 and then (for all C of B (B'First + 1 .. Colon - 1) => C in '1' .. '9')
               then
                  declare
                     Id : constant String := Outline.Canonical_Id
                       (Ada.Strings.Fixed.Trim (B (Colon + 1 .. (if Pipe = 0 then B'Last else Pipe - 1)), Ada.Strings.Both));
                  begin
                     if O.By_Uuid.Contains (Id) then
                        Append (Acc, Outline.Display (O.Rows (O.By_Uuid.Element (Id))));
                     end if;
                  end;
               end if;
            end;
         end loop;
         return To_String (Acc);
      end Text_Of;

      Before : constant String := Ada.Strings.Fixed.Trim (Text_Of (1, At_Seg - 1), Ada.Strings.Both);
      After  : constant String := Text_Of (At_Seg + 1, Natural (Segs.Length));
   begin
      if Before = "" then
         return Trimmed (After, Leading => True);
      elsif Ada.Strings.Fixed.Trim (After, Ada.Strings.Both) = "" then
         return Trimmed (Before, Leading => False);
      end if;
      return "";
   end Heading_Title;

   function Places_Of
     (O : Outline.Outline_Type; FM : Emit.File_Maps.Map; Src_Dir : String;
      Volumes : Volume_Vectors.Vector; Literal_Code : Boolean) return Place_Vectors.Vector is
      UM   : constant Unit_Maps.Map := Unit_Map_Of (O, FM);
      Result : Place_Vectors.Vector;
      package At_Maps is new Ada.Containers.Indefinite_Ordered_Maps (String, Positive);
      Seen : At_Maps.Map;                -- id -> its place in Result

      function Dir_Of (Volume : String) return String is
      begin
         for V of Volumes loop
            if To_String (V.Uuid) = Volume and then Length (V.Src_Dir) > 0 then
               return To_String (V.Src_Dir);
            end if;
         end loop;
         return Src_Dir;
      end Dir_Of;

      function Headings_Of (Path : String) return Materialize.Heading_Vectors.Vector is
      begin
         return Materialize.Headings (Materialize.Without_Excluded (Files.Read (Path), O, Literal_Code));
      exception
         when E : Materialize.Text_Error =>
            raise Build_Error with Path & ": " & Ada.Exceptions.Exception_Message (E);
      end Headings_Of;
   begin
      for D of Document_List (O, FM) loop
         declare
            Fname : constant String := To_String (D.File);
            Path  : constant String := Resolve_Path (Dir_Of (To_String (D.Row.Volume)), Fname);
            Units : constant Materialize.Str_Sets.Set := Units_Of (UM, Fname);
         begin
            if not Ends_With (Fname, ".typ") and then Ada.Directories.Exists (Path) then
               for H of Headings_Of (Path) loop
                  declare
                     Segs : constant Materialize.Segment_Vectors.Vector :=
                       Materialize.Scan (To_String (H.Text), Literal_Code);
                  begin
                     for K in 1 .. Natural (Segs.Length) loop
                        if Segs (K).Is_Token then
                           declare
                              B     : constant String := Ada.Strings.Fixed.Trim (To_String (Segs (K).Text), Ada.Strings.Both);
                              Colon : constant Natural := Ada.Strings.Fixed.Index (B, ":");
                              Pipe  : constant Natural := Ada.Strings.Fixed.Index (B, "|");
                              Id    : constant String :=
                                (if Colon = 0 then "" else Outline.Canonical_Id
                                   (Ada.Strings.Fixed.Trim (B (Colon + 1 .. (if Pipe = 0 then B'Last else Pipe - 1)), Ada.Strings.Both)));
                           begin
                              if Id /= "" and then O.By_Uuid.Contains (Id) then
                                 declare
                                    I : constant Positive := O.By_Uuid.Element (Id);
                                    E : constant Outline.Row := O.Rows (I);
                                    Token : constant String := To_String (E.Token);
                                    --  the token of this entry itself, in a heading of its own file: "c:id" for a unit, "s:id"
                                    --  or "s2:id" for a section of one
                                    Own : constant Boolean :=
                                      B (B'First) = Token (Token'First)
                                      and then (for all C of B (B'First + 1 .. Colon - 1) => C in '1' .. '9')
                                      and then (Units.Contains (Id)
                                                or else (E.K = Outline.Section and then H.Level > 1
                                                         and then Units.Contains (To_String (E.Parent))));
                                    Title : constant String := (if Own then Heading_Title (O, Segs, K) else "");
                                 begin
                                    if Own then
                                       declare
                                          Here : constant Heading_Place :=
                                            (I, To_Unbounded_String (Path), H.Line, To_Unbounded_String (Title), H.Level,
                                             (if B (Colon - 1) in '1' .. '9' then Character'Pos (B (Colon - 1)) - Character'Pos ('0')
                                              else 0));
                                       begin
                                          if not Seen.Contains (Id) then
                                             Result.Append (Here);
                                             Seen.Insert (Id, Result.Last_Index);
                                          elsif Title /= "" and then Length (Result (Seen.Element (Id)).Title) = 0 then
                                             Result.Replace_Element (Seen.Element (Id), Here);
                                          end if;
                                       end;
                                    end if;
                                 end;
                              end if;
                           end;
                        end if;
                     end loop;
                  end;
               end loop;
            end if;
         end;
      end loop;
      return Result;
   end Places_Of;

   procedure Sync_Titles
     (O : in out Outline.Outline_Type; FM : Emit.File_Maps.Map; Src_Dir : String;
      Volumes : Volume_Vectors.Vector; Literal_Code : Boolean) is
   begin
      for P of Places_Of (O, FM, Src_Dir, Volumes, Literal_Code) loop
         if Length (P.Title) > 0 then
            O.Rows (P.Index).Title := P.Title;
         end if;
      end loop;
   end Sync_Titles;

   procedure Find_Headings (Q : Request; O : out Outline.Outline_Type; Places : out Place_Vectors.Vector) is
      Src : constant String := Src_Of (Q, To_String (Q.Volume));
   begin
      O := Parse_Outline (To_String (Q.Outline_Path));
      if not Ada.Directories.Exists (Src) and then not O.Has_Volumes then
         raise Build_Error with "missing " & Src & " (the chapter sources are required)";
      end if;
      declare
         FM : constant Emit.File_Maps.Map :=
           Build_File_Map (O, (if Ada.Directories.Exists (Src) then Src else "."), Read_Filemap (To_String (Q.Filemap_Path)));
         Targets : Tokens.Str_Maps.Map;
         Cited   : Tokens.Str_Sets.Set;
      begin
         Declare_Names (To_String (Q.Outline_Path), O, FM, Src, Q.Volumes, Q.Opts.Literal_Code, Targets, Cited);
         Places := Places_Of (O, FM, Src, Q.Volumes, Q.Opts.Literal_Code);
      end;
   end Find_Headings;

   function Titled_Outline (Q : Request) return Outline.Outline_Type is
      O   : Outline.Outline_Type := Parse_Outline (To_String (Q.Outline_Path));
      Src : constant String := Src_Of (Q, To_String (Q.Volume));
   begin
      if Ada.Directories.Exists (Src) or else O.Has_Volumes then
         declare
            FM : constant Emit.File_Maps.Map :=
              Build_File_Map (O, (if Ada.Directories.Exists (Src) then Src else "."), Read_Filemap (To_String (Q.Filemap_Path)));
            Targets : Tokens.Str_Maps.Map;
            Cited   : Tokens.Str_Sets.Set;
         begin
            Declare_Names (To_String (Q.Outline_Path), O, FM, Src, Q.Volumes, Q.Opts.Literal_Code, Targets, Cited);
            Sync_Titles (O, FM, Src, Q.Volumes, Q.Opts.Literal_Code);
         end;
      end if;
      return O;
   exception
      when Build_Error =>
         --  a file map that does not hang together is reported by the stages that build from it
         return Parse_Outline (To_String (Q.Outline_Path));
   end Titled_Outline;

   procedure Write_Number_Map_Titled (Q : Request; Number_Map : String) is
   begin
      Emit.Write_Number_Map (Titled_Outline (Q), Number_Map);
   end Write_Number_Map_Titled;

   procedure Render_Book
     (Q        : Request;
      Errors   : in out Materialize.Error_List;
      Warnings : in out Materialize.Error_List) is

      O  : Outline.Outline_Type;
      R  : Tokens.Resolver;
      FM : Emit.File_Maps.Map;
      UM : Unit_Maps.Map;
      Out_Dir : constant String := To_String (Q.Out_Dir);
      Vol : constant String := To_String (Q.Volume);
   begin
      Prepare (Q, O, R, FM);
      UM := Unit_Map_Of (O, FM);
      if O.Has_Volumes and then Vol = "" then
         raise Build_Error with "the outline has volumes: name the volume to render";
      end if;
      if not Ada.Directories.Exists (Src_Of (Q, Vol)) then
         raise Build_Error with "missing " & Src_Of (Q, Vol) & " (the chapter sources are required)";
      end if;

      --  Clean and (re)create the output directory.
      if Ada.Directories.Exists (Out_Dir) then
         declare
            Search : Ada.Directories.Search_Type;
            Ent    : Ada.Directories.Directory_Entry_Type;
         begin
            Ada.Directories.Start_Search (Search, Out_Dir, "");
            while Ada.Directories.More_Entries (Search) loop
               Ada.Directories.Get_Next_Entry (Search, Ent);
               if Ends_With (Ada.Directories.Simple_Name (Ent), ".md") then
                  Ada.Directories.Delete_File (Ada.Directories.Full_Name (Ent));
               end if;
            end loop;
            Ada.Directories.End_Search (Search);
         end;
      end if;
      Ada.Directories.Create_Path (Out_Dir);

      declare
         Files_List : constant Str_Vectors.Vector := Ordered_Files (O, FM, Vol);
         Page_Ids   : Emit.Id_Vectors.Vector;
      begin
         --  Pass A: register anchors across all source files (of every volume: a page reference may point
         --  into another volume), and pre-scan the set (or read what a run before it found).
         if O.Has_Volumes then
            if Has_Registry (Q) then
               Load_Registry (R, To_String (Q.Registry_Path));
            else
               Register_All_Anchors (R, O, FM, Q);
               Pre_Scan (R, O, FM, UM, Q, Errors, Warnings);
            end if;
         else
            for Fname of Files_List loop
               declare
                  Path : constant String := Resolve_Path (Src_Of (Q, Vol), To_String (Fname));
               begin
                  if Ada.Directories.Exists (Path) then
                     Register_Anchors (R, Path, Materialize.Without_Excluded (Files.Read (Path), O, Q.Opts.Literal_Code),
                                       Q.Opts.Literal_Code);
                  end if;
               end;
            end loop;
         end if;

         --  Pass B: materialize each file.
         for Fname of Files_List loop
            declare
               Path : constant String := Resolve_Path (Src_Of (Q, Vol), To_String (Fname));
            begin
               if Ada.Directories.Exists (Path) then
                  Materialize.Materialize_File
                    (R, Path,
                     Ada.Directories.Compose (Out_Dir, Ada.Directories.Simple_Name (To_String (Fname))),
                     Units_Of (UM, To_String (Fname)), Q.Opts, Errors, Warnings);
               end if;
            end;
         end loop;

         if Length (Q.Number_Map) > 0 then
            Emit.Write_Number_Map (O, To_String (Q.Number_Map), Vol);
         end if;

         if Length (Q.Template_Path) > 0 then
            if not Ada.Directories.Exists (To_String (Q.Template_Path)) then
               raise Build_Error with
                 "missing " & To_String (Q.Template_Path) & " (the Typst template is required)";
            end if;
            if O.Has_Volumes then
               for E of O.Rows loop
                  if To_String (E.Volume) = Vol and then E.K /= Outline.Volume then
                     Page_Ids.Append (To_String (E.Uuid));
                  end if;
               end loop;
               for Cur in R.Anchor_Vol.Iterate loop
                  if Tokens.Str_Maps.Element (Cur) = Vol then
                     Page_Ids.Append (Tokens.Str_Maps.Key (Cur));
                  end if;
               end loop;
               for Oc of R.Occs loop
                  if To_String (Oc.Volume) = Vol then
                     Page_Ids.Append (To_String (Oc.Id));
                  end if;
               end loop;
            end if;
            Emit.Write_Book_Typ
              (O, FM, To_String (Q.Template_Path),
               Ada.Directories.Compose (Out_Dir, To_String (Q.Book_Name)), Vol, Page_Ids,
               To_String (Q.Half_Title));
         end if;
      end;
   end Render_Book;

   function Render
     (Outline_Path  : String;
      Src_Dir       : String;
      Filemap_Path  : String;
      Template_Path : String;
      Out_Dir       : String;
      Number_Map    : String;
      Book_Name     : String := "book.typ") return Materialize.Error_List is
      Q        : Request;
      Errors   : Materialize.Error_List;
      Warnings : Materialize.Error_List;
   begin
      Q.Outline_Path := To_Unbounded_String (Outline_Path);
      Q.Src_Dir := To_Unbounded_String (Src_Dir);
      Q.Filemap_Path := To_Unbounded_String (Filemap_Path);
      Q.Template_Path := To_Unbounded_String (Template_Path);
      Q.Out_Dir := To_Unbounded_String (Out_Dir);
      Q.Number_Map := To_Unbounded_String (Number_Map);
      Q.Book_Name := To_Unbounded_String (Book_Name);
      Render_Book (Q, Errors, Warnings);
      return Errors;
   end Render;

   -- ── number-map ───────────────────────────────────────────────────────────

   procedure Write_Number_Map_Only (Outline_Path : String; Number_Map : String) is
   begin
      Write_Number_Map_Volume (Outline_Path, Number_Map, "");
   end Write_Number_Map_Only;

   procedure Write_Number_Map_Volume (Outline_Path : String; Number_Map : String; Volume : String) is
   begin
      if not Ada.Directories.Exists (Outline_Path) then
         raise Build_Error with
           "missing " & Outline_Path & " (needed to write " & Number_Map & ")";
      end if;
      Emit.Write_Number_Map (Outline.Load (Outline_Path), Number_Map, Volume);
   end Write_Number_Map_Volume;

   procedure Write_Number_Maps
     (Q : Request; Whole : String; Paths : Path_Vectors.Vector) is
      O : Outline.Outline_Type;
   begin
      if not Ada.Directories.Exists (To_String (Q.Outline_Path)) then
         raise Build_Error with "missing " & To_String (Q.Outline_Path) & " (needed to write " & Whole & ")";
      end if;
      O := Titled_Outline (Q);
      Emit.Write_Number_Map (O, Whole);
      for I in 1 .. Natural (Q.Volumes.Length) loop
         Emit.Write_Number_Map (O, To_String (Paths (I)), To_String (Q.Volumes (I).Uuid));
      end loop;
   end Write_Number_Maps;

   function Documents
     (Outline_Path : String; Src_Dir : String; Filemap_Path : String; Volume : String := "")
      return Document_Vectors.Vector
   is
      O  : Outline.Outline_Type := Parse_Outline (Outline_Path);
      FM : constant Emit.File_Maps.Map :=
        Build_File_Map (O, Src_Dir, Read_Filemap (Filemap_Path));
   begin
      Sync_Titles (O, FM, Src_Dir, Volume_Vectors.Empty_Vector, False);
      return Document_List (O, FM, Volume);
   end Documents;

   function Parse_Outline (Outline_Path : String) return Outline.Outline_Type is
   begin
      if not Ada.Directories.Exists (Outline_Path) then
         raise Build_Error with "missing " & Outline_Path & " (needed to read the volumes)";
      end if;
      return Outline.Load (Outline_Path);
   end Parse_Outline;

   -- ── check ────────────────────────────────────────────────────────────────

   function Check_Book
     (Q        : Request;
      Errors   : in out Materialize.Error_List;
      Warnings : in out Materialize.Error_List) return Check_Result is

      O     : Outline.Outline_Type;
      R     : Tokens.Resolver;
      FM    : Emit.File_Maps.Map;
      UM    : Unit_Maps.Map;
      Fmap  : constant Emit.File_Maps.Map := Read_Filemap (To_String (Q.Filemap_Path));
      Res   : Check_Result := (others => 0);

      --  check the book, or one volume of the set
      procedure Check_One (Vol : String) is
         Src_Dir : constant String := Src_Of (Q, Vol);
      begin
         if not Ada.Directories.Exists (Src_Dir) then
            raise Build_Error with "missing " & Src_Dir & " (needed to check the book)";
         end if;
         R.Current_Vol := To_Unbounded_String (Vol);

         --  unmatched files: fatal only when no filemap was in play (heading
         --  fallback), matching render.py; otherwise a warning.
         declare
            Unmatched : constant Str_Vectors.Vector := Compute_Unmatched (Src_Dir, FM, O, Vol);
         begin
            Res.Unmatched := Res.Unmatched + Natural (Unmatched.Length);
            for F of Unmatched loop
               declare
                  Msg : constant String :=
                    "file '" & To_String (F) & "' has no matching outline token in its "
                    & "heading — fix the heading, add it to the outline, or remove the file";
               begin
                  if Fmap.Is_Empty then
                     Errors.Append (To_Unbounded_String (Msg));
                  else
                     Warnings.Append (To_Unbounded_String (Msg & " (excluded from book)"));
                  end if;
               end;
            end loop;
         end;

         --  matched vs missing entries (parts and sections may be fileless).
         for I in 1 .. Natural (O.Rows.Length) loop
            declare
               E : Outline.Row renames O.Rows (I);
            begin
               if Vol /= "" and then To_String (E.Volume) /= Vol then
                  null;
               elsif E.K in Outline.Section | Outline.Part | Outline.Figure | Outline.Volume then
                  null;
               elsif FM.Contains (To_String (E.Token)) then
                  Res.Matched := Res.Matched + 1;
               else
                  Res.Missing := Res.Missing + 1;
                  Warnings.Append
                    (To_Unbounded_String
                       ("outline entry " & To_String (E.Token) & " '"
                        & To_String (E.Title) & "' has no source file"));
               end if;
            end;
         end loop;

         --  resolve every token (the anchors were registered first)
         for Fname of Ordered_Files (O, FM, Vol) loop
            declare
               Path : constant String := Resolve_Path (Src_Dir, To_String (Fname));
            begin
               if Ada.Directories.Exists (Path) then
                  Materialize.Check_File (R, Path, Units_Of (UM, To_String (Fname)), Q.Opts, Errors, Warnings);
               end if;
            end;
         end loop;
      end Check_One;
   begin
      Trace ("before check");
      Prepare (Q, O, R, FM);
      Trace ("load outline and filemap");
      UM := Unit_Map_Of (O, FM);
      Trace ("unit map");
      Res.Rows := Natural (O.Rows.Length);

      --  anchors first, across every volume
      if O.Has_Volumes then
         Register_All_Anchors (R, O, FM, Q);
         Trace ("anchors");
         Pre_Scan (R, O, FM, UM, Q, Errors, Warnings);
         Trace ("pre-scan");
         for V of Q.Volumes loop
            Check_One (To_String (V.Uuid));
            Trace ("check volume " & To_String (V.Uuid));
         end loop;
      else
         for Fname of Ordered_Files (O, FM) loop
            declare
               Path : constant String := Resolve_Path (Src_Of (Q, ""), To_String (Fname));
            begin
               if Ada.Directories.Exists (Path) then
                  Register_Anchors (R, Path, Materialize.Without_Excluded (Files.Read (Path), O, Q.Opts.Literal_Code),
                                       Q.Opts.Literal_Code);
               end if;
            end;
         end loop;
         Check_One ("");
      end if;
      return Res;
   end Check_Book;

   function Check
     (Outline_Path : String;
      Src_Dir      : String;
      Filemap_Path : String;
      Errors       : in out Materialize.Error_List;
      Warnings     : in out Materialize.Error_List) return Check_Result is
      Q : Request;
   begin
      if not Ada.Directories.Exists (Outline_Path) then
         raise Build_Error with "missing " & Outline_Path & " (needed to check the book)";
      end if;
      if not Ada.Directories.Exists (Src_Dir) then
         raise Build_Error with "missing " & Src_Dir & " (needed to check the book)";
      end if;
      Q.Outline_Path := To_Unbounded_String (Outline_Path);
      Q.Src_Dir := To_Unbounded_String (Src_Dir);
      Q.Filemap_Path := To_Unbounded_String (Filemap_Path);
      return Check_Book (Q, Errors, Warnings);
   end Check;

   -- ── uuid ─────────────────────────────────────────────────────────────────

   --  Track the highest idNNNNN seen in Text (the "id" is two literal letters
   --  followed by exactly five digits; a trailing ".MINOR" is ignored).
   procedure Scan_Uuids (Text : String; Max : in out Natural) is
      P : Natural := Text'First;
   begin
      while P + 6 <= Text'Last loop
         if Text (P .. P + 1) = "id"
           and then (for all K in P + 2 .. P + 6 => Text (K) in '0' .. '9')
         then
            declare
               N : Natural := 0;
               Q : Natural := P + 2;
            begin
               --  the whole run of digits: an id has five to nine
               while Q <= Text'Last and then Q < P + 11 and then Text (Q) in '0' .. '9' loop
                  N := N * 10 + (Character'Pos (Text (Q)) - Character'Pos ('0'));
                  Q := Q + 1;
               end loop;
               if N > Max then
                  Max := N;
               end if;
               P := Q;
            end;
         else
            P := P + 1;
         end if;
      end loop;
   end Scan_Uuids;

   function Next_Uuid (Outline_Path : String; Src_Dir : String) return String is
      Max : Natural := 0;
   begin
      if Ada.Directories.Exists (Outline_Path) then
         Scan_Uuids (Files.Read (Outline_Path), Max);
      end if;
      if Ada.Directories.Exists (Src_Dir) then
         for Fname of List_Md (Src_Dir) loop
            Scan_Uuids
              (Files.Read (Ada.Directories.Compose (Src_Dir, To_String (Fname))),
               Max);
         end loop;
      end if;

      declare
         Next : constant Natural := Max + 1;
         D    : constant String :=
           Ada.Strings.Fixed.Trim (Natural'Image (Next), Ada.Strings.Left);
      begin
         case D'Length is
            when 1      => return "id0000" & D;
            when 2      => return "id000" & D;
            when 3      => return "id00" & D;
            when 4      => return "id0" & D;
            when others => return "id" & D;
         end case;
      end;
   end Next_Uuid;

end Build;
