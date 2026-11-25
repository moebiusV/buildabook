--  buildabook_cli.adb — the buildabook command line.
--
--  buildabook [typst|pdf|cover] [options]
--
--  With no subcommand, build all three stages in order, building whatever it
--  can: render the Typst book, compile the PDF, then (if a cover exists)
--  update its spine and compile it.  A missing or failing stage is reported
--  and the next stage is still attempted when its own inputs are present —
--  no cover.typ only means the cover is skipped, never that the book or the
--  PDF is blocked.
--
--  Exit status (see EXIT STATUS in buildabook(1)): 0 success, 1 an error in the book or in
--  the build (an unresolved token, a malformed outline, a missing file, typst failing),
--  2 a usage error (an unknown subcommand or option, an option without its value).

with Ada.Command_Line;
with Ada.Containers;
with Ada.Directories;
with Ada.Exceptions;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Ada.Text_IO;

with Build;
with Config;
with Files;
with Materialize;
with Outline;
with Readme;
with Tokens;
with Shell;
with Spine;

procedure Buildabook_Cli is

   use Ada.Strings.Unbounded;
   use Ada.Text_IO;
   use type Outline.Kind;

   -- ── configuration ────────────────────────────────────────────────────────

   type Run_Config is record
      Outline    : Unbounded_String;
      Src        : Unbounded_String;
      Out_Dir    : Unbounded_String;
      Filemap    : Unbounded_String;   -- "" = none
      Template   : Unbounded_String;
      Html_Template : Unbounded_String;
      Number_Map : Unbounded_String;
      Slug       : Unbounded_String;
      Pdf        : Unbounded_String;
      Html       : Unbounded_String;
      Cover_Src  : Unbounded_String;
      Cover_Out  : Unbounded_String;
      Description : Unbounded_String;  -- the readme's header file
      Readme_Out : Unbounded_String;
      Md_Out     : Unbounded_String;   -- the plain Markdown copy
      Literal_Code : Boolean := False;
      --  a set of volumes: Volume is the uuid of the volume this configuration is for, Vols names them all
      Is_Set     : Boolean := False;
      Volume     : Unbounded_String;
      Base_Out   : Unbounded_String;   -- the out directory of the whole book (the volumes have subdirectories)
      Vols       : Build.Volume_Vectors.Vector;
   end record;

   Usage_Error : exception;

   --  the exit status
   Exit_Ok    : constant := 0;
   Exit_Error : constant := 1;   -- an error in the book or the build
   Exit_Usage : constant := 2;   -- a usage error

   function Argument_Value (Name : String; Default : String) return String is
      Long : constant String := "--" & Name;
   begin
      for I in 1 .. Ada.Command_Line.Argument_Count loop
         declare
            A : constant String := Ada.Command_Line.Argument (I);
         begin
            if A = Long then
               if I < Ada.Command_Line.Argument_Count then
                  return Ada.Command_Line.Argument (I + 1);
               end if;
               return "";
            elsif A'Length > Long'Length
              and then A (A'First .. A'First + Long'Length - 1) = Long
              and then A (A'First + Long'Length) = '='
            then
               return A (A'First + Long'Length + 1 .. A'Last);
            end if;
         end;
      end loop;
      return Default;
   end Argument_Value;

   function Has_Flag (Name : String) return Boolean is
      Long : constant String := "--" & Name;
   begin
      for I in 1 .. Ada.Command_Line.Argument_Count loop
         declare
            A : constant String := Ada.Command_Line.Argument (I);
         begin
            if A = Long then
               return True;
            elsif A'Length > Long'Length
              and then A (A'First .. A'First + Long'Length - 1) = Long
              and then A (A'First + Long'Length) = '='
            then
               return True;
            end if;
         end;
      end loop;
      return False;
   end Has_Flag;

   type Stage is (S_Typst, S_Pdf, S_Html, S_Cover, S_Check, S_Number_Map, S_Uuid, S_Readme, S_Markdown, S_All);

   function Subcommand return Stage is
   begin
      if Ada.Command_Line.Argument_Count >= 1 then
         declare
            A : constant String := Ada.Command_Line.Argument (1);
         begin
            if A = "typst" then
               return S_Typst;
            elsif A = "pdf" then
               return S_Pdf;
            elsif A = "html" then
               return S_Html;
            elsif A = "cover" then
               return S_Cover;
            elsif A = "check" then
               return S_Check;
            elsif A = "number-map" then
               return S_Number_Map;
            elsif A = "uuid" then
               return S_Uuid;
            elsif A = "readme" then
               return S_Readme;
            elsif A = "markdown" then
               return S_Markdown;
            elsif A'Length > 0 and then A (A'First) /= '-' then
               raise Usage_Error with "unknown subcommand '" & A & "'";
            end if;
         end;
      end if;
      return S_All;
   end Subcommand;

   --  every option is an --option with a value (--name VALUE or --name=VALUE) or a flag; anything else is a
   --  usage error (a typo must not build the book with the wrong settings, and must not exit 0)
   procedure Check_Usage (Sub : Stage) is
      Valued : constant array (Positive range <>) of access constant String :=
        [new String'("config"), new String'("outline"), new String'("src"), new String'("out"),
         new String'("filemap"), new String'("template"), new String'("html-template"),
         new String'("number-map"), new String'("slug"), new String'("pdf"), new String'("html"),
         new String'("cover-src"), new String'("cover"), new String'("description"),
         new String'("readme"), new String'("md-out"), new String'("volume")];
      I : Positive := 1;
      Positionals : Natural := 0;
      Sub_Seen : Boolean := False;
   begin
      while I <= Ada.Command_Line.Argument_Count loop
         declare
            A : constant String := Ada.Command_Line.Argument (I);
         begin
            if A'Length >= 2 and then A (A'First .. A'First + 1) = "--" then
               declare
                  Eq   : constant Natural := Ada.Strings.Fixed.Index (A, "=");
                  Name : constant String := (if Eq = 0 then A (A'First + 2 .. A'Last) else A (A'First + 2 .. Eq - 1));
                  Known : Boolean := False;
               begin
                  if Name = "help" or else Name = "literal-code" then
                     if Eq /= 0 then
                        raise Usage_Error with "option --" & Name & " takes no value";
                     end if;
                     Known := True;
                  else
                     for V of Valued loop
                        if V.all = Name then
                           Known := True;
                           if Eq = 0 then
                              if I = Ada.Command_Line.Argument_Count then
                                 raise Usage_Error with "option --" & Name & " needs a value";
                              end if;
                              I := I + 1;
                           end if;
                        end if;
                     end loop;
                  end if;
                  if not Known then
                     raise Usage_Error with "unknown option " & A;
                  end if;
               end;
            elsif A = "-h" then
               null;
            elsif A'Length > 0 and then A (A'First) = '-' then
               raise Usage_Error with "unknown option " & A;
            elsif not Sub_Seen and then I = 1 then
               Sub_Seen := True;         -- the subcommand itself, checked by Subcommand
            else
               Positionals := Positionals + 1;
            end if;
         end;
         I := I + 1;
      end loop;
      if Positionals > (if Sub = S_Uuid then 1 else 0) then
         raise Usage_Error with "unexpected argument";
      end if;
   end Check_Usage;

   function Detect_Template return String is
   begin
      if Ada.Directories.Exists ("book.header.typ") then
         return "book.header.typ";
      elsif Ada.Directories.Exists ("book.prefix.typ") then
         return "book.prefix.typ";
      end if;
      return "";
   end Detect_Template;

   function Detect_Html_Template return String is
   begin
      if Ada.Directories.Exists ("book.html.typ") then
         return "book.html.typ";
      end if;
      return "";
   end Detect_Html_Template;

   function Load_Config return Run_Config is
      Slug_Default : constant String :=
        Ada.Directories.Simple_Name (Ada.Directories.Current_Directory);
      Cfg : constant Config.Book_Config :=
        Config.Load (Argument_Value ("config", "book.conf"));

      --  flag > book.conf > built-in default
      function V (Flag : String; Cfg_Val : String; Default : String) return String is
      begin
         if Has_Flag (Flag) then
            return Argument_Value (Flag, Default);
         elsif Cfg_Val /= "" then
            return Cfg_Val;
         else
            return Default;
         end if;
      end V;

      Slug : constant String := V ("slug", To_String (Cfg.Slug), Slug_Default);
   begin
      return Run_Config'
        (Outline    => To_Unbounded_String
                         (V ("outline", To_String (Cfg.Outline), "outline.txt")),
         Src        => To_Unbounded_String
                         (V ("src", To_String (Cfg.Src), "chapters")),
         Out_Dir    => To_Unbounded_String
                         (V ("out", To_String (Cfg.Out_Dir), "rendered")),
         Filemap    => To_Unbounded_String
                         (V ("filemap", "",
                            (if Ada.Directories.Exists ("filemap.txt")
                             then "filemap.txt" else ""))),
         Template   => To_Unbounded_String
                         (V ("template", To_String (Cfg.Template), Detect_Template)),
         Html_Template => To_Unbounded_String
                         (V ("html-template", To_String (Cfg.Html_Template),
                             Detect_Html_Template)),
         Number_Map => To_Unbounded_String
                         (V ("number-map", To_String (Cfg.Number_Map), "number_map.csv")),
         Slug       => To_Unbounded_String (Slug),
         Pdf        => To_Unbounded_String (V ("pdf", "", Slug & ".pdf")),
         Html       => To_Unbounded_String (V ("html", "", Slug & ".html")),
         Cover_Src  => To_Unbounded_String
                         (V ("cover-src", To_String (Cfg.Cover_Src), "cover.typ")),
         Cover_Out  => To_Unbounded_String
                         (V ("cover", To_String (Cfg.Cover_Out), Slug & "-cover.pdf")),
         Description => To_Unbounded_String (Argument_Value ("description", "DESCRIPTION.md")),
         Readme_Out => To_Unbounded_String (Argument_Value ("readme", "README.md")),
         Md_Out     => To_Unbounded_String (V ("md-out", To_String (Cfg.Markdown_Out), "rendered-md")),
         Literal_Code => Has_Flag ("literal-code") or else To_String (Cfg.Literal_Code) in "yes" | "true" | "on" | "1",
         Is_Set     => False,
         Volume     => Null_Unbounded_String,
         Base_Out   => To_Unbounded_String (V ("out", To_String (Cfg.Out_Dir), "rendered")),
         Vols       => <>);
   end Load_Config;

   function Load_Volume_Config return Config.Volume_Vectors.Vector is
   begin
      return Config.Load (Argument_Value ("config", "book.conf")).Volumes;
   end Load_Volume_Config;

   --  The directory part of a path, with its slash ("" for none).
   function Dir_Of (Path : String) return String is
   begin
      for I in reverse Path'Range loop
         if Path (I) = '/' then
            return Path (Path'First .. I);
         end if;
      end loop;
      return "";
   end Dir_Of;

   function Base_Of (Path : String) return String is
   begin
      return Path (Path'First + Dir_Of (Path)'Length .. Path'Last);
   end Base_Of;

   --  If the outline has volumes, make C a set: every volume's sources and slug from the volumes block of
   --  book.conf (a volume that is not described is an error, found by the stage that needs it).
   procedure Detect_Set (C : in out Run_Config) is
      Vcfg : constant Config.Volume_Vectors.Vector := Load_Volume_Config;
   begin
      if not Ada.Directories.Exists (To_String (C.Outline)) then
         return;
      end if;
      declare
         O : constant Outline.Outline_Type := Build.Parse_Outline (To_String (C.Outline));
      begin
         if not O.Has_Volumes then
            return;
         end if;
         C.Is_Set := True;
         for E of O.Rows loop
            if E.K = Outline.Volume then
               declare
                  Src  : Unbounded_String := C.Src;
                  Slug : Unbounded_String := C.Slug & "-" & E.Uuid;
               begin
                  for Vc of Vcfg loop
                     if Vc.Uuid = E.Uuid then
                        if Length (Vc.Src) > 0 then
                           Src := Vc.Src;
                        end if;
                        if Length (Vc.Slug) > 0 then
                           Slug := Vc.Slug;
                        end if;
                     end if;
                  end loop;
                  C.Vols.Append (Build.Volume_Source'(Uuid => E.Uuid, Src_Dir => Src, Slug => Slug));
               end;
            end if;
         end loop;
      end;
   end Detect_Set;

   --  the configuration of one volume of a set: its sources, template, slug and output files
   function For_Volume (C : Run_Config; Uuid : String) return Run_Config is
      R    : Run_Config := C;
      Vcfg : constant Config.Volume_Vectors.Vector := Load_Volume_Config;
      Slug : Unbounded_String;
   begin
      for V of C.Vols loop
         if To_String (V.Uuid) = Uuid then
            R.Volume := V.Uuid;
            R.Src := V.Src_Dir;
            Slug := V.Slug;
         end if;
      end loop;
      R.Slug := Slug;
      R.Out_Dir := To_Unbounded_String (To_String (C.Base_Out) & "/" & To_String (Slug));
      R.Number_Map := To_Unbounded_String
        (Dir_Of (To_String (C.Number_Map)) & To_String (Slug) & "-" & Base_Of (To_String (C.Number_Map)));
      R.Pdf := To_Unbounded_String (To_String (Slug) & ".pdf");
      R.Html := To_Unbounded_String (To_String (Slug) & ".html");
      R.Cover_Src := To_Unbounded_String (To_String (Slug) & "-cover.typ");
      R.Cover_Out := To_Unbounded_String (To_String (Slug) & "-cover.pdf");
      R.Description := To_Unbounded_String ("DESCRIPTION-" & To_String (Slug) & ".md");
      R.Readme_Out := To_Unbounded_String ("README-" & To_String (Slug) & ".md");
      R.Md_Out := To_Unbounded_String (To_String (C.Md_Out) & "/" & To_String (Slug));
      for Vc of Vcfg loop
         if To_String (Vc.Uuid) = Uuid then
            if Length (Vc.Template) > 0 then R.Template := Vc.Template; end if;
            if Length (Vc.Html_Template) > 0 then R.Html_Template := Vc.Html_Template; end if;
            if Length (Vc.Cover_Src) > 0 then R.Cover_Src := Vc.Cover_Src; end if;
            if Length (Vc.Cover_Out) > 0 then R.Cover_Out := Vc.Cover_Out; end if;
            if Length (Vc.Description) > 0 then R.Description := Vc.Description; end if;
            if Length (Vc.Readme) > 0 then R.Readme_Out := Vc.Readme; end if;
         end if;
      end loop;
      return R;
   end For_Volume;

   function Request_Of (C : Run_Config; Template : String; Book_Name : String; Plain : Boolean) return Build.Request is
      Q : Build.Request;
   begin
      Q.Outline_Path := C.Outline;
      Q.Src_Dir := C.Src;
      Q.Filemap_Path := C.Filemap;
      Q.Template_Path := To_Unbounded_String (Template);
      Q.Out_Dir := (if Plain then C.Md_Out else C.Out_Dir);
      Q.Number_Map := (if Plain then Null_Unbounded_String else C.Number_Map);
      Q.Book_Name := To_Unbounded_String (Book_Name);
      Q.Volume := C.Volume;
      Q.Volumes := C.Vols;
      Q.Pages_Dir := C.Base_Out;
      Q.Opts := (Markdown_Only => Plain, Literal_Code => C.Literal_Code);
      return Q;
   end Request_Of;

   -- ── output helpers ───────────────────────────────────────────────────────

   procedure Msg (S : String) is
   begin
      Put_Line (S);
   end Msg;

   procedure Err (S : String) is
   begin
      Put_Line (Standard_Error, "buildabook: " & S);
   end Err;

   procedure Warn (S : String) is
   begin
      Put_Line (Standard_Error, "buildabook: warning: " & S);
   end Warn;

   function Sh_Quote (S : String) return String is
   begin
      return "'" & S & "'";
   end Sh_Quote;

   procedure Usage is
   begin
      Put_Line ("buildabook — the outline-language book builder");
      New_Line;
      Put_Line ("Usage: buildabook [typst|pdf|html|cover] [options]");
      New_Line;
      Put_Line ("With no subcommand, build all three stages in order:");
      Put_Line ("  typst       render rendered/book.typ + number_map.csv from outline.txt");
      Put_Line ("  pdf         compile rendered/book.typ to a PDF");
      Put_Line ("  html        render the book with the HTML template and compile it to one HTML file");
      Put_Line ("  cover       update the cover spine and compile cover.typ");
      Put_Line ("  check       validate outline + filemap + tokens, emit nothing");
      Put_Line ("  number-map  write number_map.csv only");
      Put_Line ("  markdown    resolve every token, write plain Markdown (no page markers, no raw Typst)");
      Put_Line ("  uuid [c|p|d|n|u|s|v|f]  print the next free UUID (optionally prefixed)");
      Put_Line ("  readme      rebuild README.md from DESCRIPTION.md + .desc sidecars");
      New_Line;
      Put_Line ("Each stage reports what is missing and what it needs, and a");
      Put_Line ("missing or failing stage never blocks the others — no cover.typ");
      Put_Line ("just means the cover is skipped.");
      New_Line;
      Put_Line ("Options (all optional):");
      Put_Line ("  --config PATH       book config (default book.conf if present)");
      Put_Line ("  --outline PATH      outline file (default outline.txt)");
      Put_Line ("  --src DIR           chapter source directory (default chapters)");
      Put_Line ("  --out DIR           render output directory (default rendered)");
      Put_Line ("  --filemap PATH      UUID:filename map (default filemap.txt if present)");
      Put_Line ("  --template PATH     Typst template (default book.header.typ or book.prefix.typ)");
      Put_Line ("  --html-template PATH  Typst template for html (default book.html.typ)");
      Put_Line ("  --number-map PATH   CSV audit output (default number_map.csv)");
      Put_Line ("  --slug NAME         book slug for output names (default: directory name)");
      Put_Line ("  --pdf PATH          book PDF output (default <slug>.pdf)");
      Put_Line ("  --html PATH         book HTML output (default <slug>.html)");
      Put_Line ("  --cover-src PATH    cover source (default cover.typ)");
      Put_Line ("  --cover PATH        cover PDF output (default <slug>-cover.pdf)");
      Put_Line ("  --description PATH  book header for the readme (default DESCRIPTION.md)");
      Put_Line ("  --readme PATH       readme output (default README.md)");
      Put_Line ("  --md-out DIR        plain Markdown output (default rendered-md)");
      Put_Line ("  --literal-code      leave {{ }} in fenced code and code spans as it is");
      Put_Line ("  --volume NAME       a set of volumes: this volume only (slug or UUID)");
      New_Line;
      Put_Line ("Exit status: 0 success; 1 an error in the book or the build; 2 a usage error.");
   end Usage;

   -- ── stages ───────────────────────────────────────────────────────────────

   --  set by Run_Pdf / Run_Typst for the build of a set of volumes
   Pages_Changed : Boolean := False;       -- a page map was written that differs from the one before
   Cover_Skipped : Boolean := False;       -- the cover was skipped (no cover source or no PDF): not a failure
   Quiet_Pending : Boolean := False;       -- do not warn about pages of other volumes that are not known yet

   procedure Print_Problems (Errors, Warnings : Materialize.Error_List) is
   begin
      for I in 1 .. Natural (Warnings.Length) loop
         declare
            W : constant String := To_String (Warnings (I));
         begin
            if not (Quiet_Pending and then Ada.Strings.Fixed.Index (W, "is not known yet") /= 0) then
               Warn (W);
            end if;
         end;
      end loop;
      for I in 1 .. Natural (Errors.Length) loop
         Err (To_String (Errors (I)));
      end loop;
   end Print_Problems;

   procedure Run_Typst (C : Run_Config; Ok : out Boolean) is
      Errors   : Materialize.Error_List;
      Warnings : Materialize.Error_List;
   begin
      if not Ada.Directories.Exists (To_String (C.Outline)) then
         Err ("missing " & To_String (C.Outline) & " (needed to render the book)");
         Ok := False;
         return;
      end if;
      if not Ada.Directories.Exists (To_String (C.Src)) then
         Err ("missing " & To_String (C.Src) & " (needed for the chapter sources)");
         Ok := False;
         return;
      end if;
      if To_String (C.Template) = "" then
         Err ("missing a Typst template (needs book.header.typ or book.prefix.typ)");
         Ok := False;
         return;
      end if;
      if not Ada.Directories.Exists (To_String (C.Template)) then
         Err ("missing " & To_String (C.Template) & " (needed to render book.typ)");
         Ok := False;
         return;
      end if;

      begin
         Build.Render_Book
           (Request_Of (C, To_String (C.Template), "book.typ", False), Errors, Warnings);
      exception
         when E : others =>
            Err (Ada.Exceptions.Exception_Message (E));
            Ok := False;
            return;
      end;

      Print_Problems (Errors, Warnings);
      if Natural (Errors.Length) /= 0 then
         --  the book was written, with {{ERROR:...}} where a token did not resolve, but it is not a book
         Err (Ada.Strings.Fixed.Trim (Natural'Image (Natural (Errors.Length)), Ada.Strings.Left)
              & " error(s): " & To_String (C.Out_Dir) & "/book.typ has unresolved tokens");
         Ok := False;
         return;
      end if;
      Msg ("built " & To_String (C.Out_Dir) & "/book.typ");
      Ok := True;
   end Run_Typst;

   --  record the page of every anchor of a volume (from the block at the end of its book.typ)
   procedure Write_Page_Map (C : Run_Config; Book_Typ : String; Ok : out Boolean) is
      Tmp  : constant String := To_String (C.Base_Out) & "/" & To_String (C.Slug) & ".pages.json";
      Csv  : constant String := To_String (C.Base_Out) & "/" & To_String (C.Slug) & ".pages.csv";
   begin
      Ok := True;
      --  typst 0.15 reads it with `typst eval`, earlier versions only have `typst query`
      if Shell.Run ("{ typst eval 'query(<buildabook-pagemap>).first().value' --in " & Sh_Quote (Book_Typ)
                    & " > " & Sh_Quote (Tmp) & " 2>/dev/null || typst query " & Sh_Quote (Book_Typ)
                    & " '<buildabook-pagemap>' --field value --one > " & Sh_Quote (Tmp) & " 2>/dev/null; }") /= 0
      then
         Err ("typst could not read the page map of " & Book_Typ);
         Ok := False;
         return;
      end if;
      declare
         New_Csv : constant String := Build.Page_Map_Csv (Files.Read (Tmp));
         Old_Csv : constant String := (if Ada.Directories.Exists (Csv) then Files.Read (Csv) else "");
      begin
         Ada.Directories.Delete_File (Tmp);
         if New_Csv /= Old_Csv then
            Files.Write (Csv, New_Csv);
            Pages_Changed := True;
         end if;
      end;
   end Write_Page_Map;

   procedure Run_Pdf (C : Run_Config; Ok : out Boolean) is
      Book_Typ : constant String := To_String (C.Out_Dir) & "/book.typ";
   begin
      if not Ada.Directories.Exists (Book_Typ) then
         Err ("missing " & Book_Typ & " (needed to compile the PDF — run the typst stage first)");
         Ok := False;
         return;
      end if;
      if Shell.Run ("command -v typst >/dev/null 2>&1") /= 0 then
         Err ("missing typst (needed to compile the PDF — install typst-cli)");
         Ok := False;
         return;
      end if;
      if Shell.Run ("typst compile " & Sh_Quote (Book_Typ) & " "
                    & Sh_Quote (To_String (C.Pdf))) /= 0
      then
         Err ("typst failed to compile " & Book_Typ);
         Ok := False;
         return;
      end if;
      if C.Is_Set then
         declare
            Pm_Ok : Boolean;
         begin
            Write_Page_Map (C, Book_Typ, Pm_Ok);
            if not Pm_Ok then
               Ok := False;
               return;
            end if;
         end;
      end if;
      Msg ("built " & To_String (C.Pdf));
      Ok := True;
   end Run_Pdf;

   procedure Run_Html (C : Run_Config; Ok : out Boolean) is
      Errors   : Materialize.Error_List;
      Warnings : Materialize.Error_List;
      Book_Typ : constant String := To_String (C.Out_Dir) & "/book-html.typ";
   begin
      if To_String (C.Html_Template) = "" then
         Err ("missing an HTML template (needs book.html.typ or html-template in book.conf)");
         Ok := False;
         return;
      end if;
      if not Ada.Directories.Exists (To_String (C.Html_Template)) then
         Err ("missing " & To_String (C.Html_Template) & " (the HTML template)");
         Ok := False;
         return;
      end if;
      if not Ada.Directories.Exists (To_String (C.Outline)) then
         Err ("missing " & To_String (C.Outline) & " (needed to render the book)");
         Ok := False;
         return;
      end if;
      if not Ada.Directories.Exists (To_String (C.Src)) then
         Err ("missing " & To_String (C.Src) & " (needed for the chapter sources)");
         Ok := False;
         return;
      end if;

      --  the same tokens, numbering and chapter files as the PDF, with the HTML
      --  template; the result is rendered/book-html.typ, so book.typ is untouched
      begin
         Build.Render_Book
           (Request_Of (C, To_String (C.Html_Template), "book-html.typ", False), Errors, Warnings);
      exception
         when E : others =>
            Err (Ada.Exceptions.Exception_Message (E));
            Ok := False;
            return;
      end;
      Print_Problems (Errors, Warnings);
      if Natural (Errors.Length) /= 0 then
         Err (Ada.Strings.Fixed.Trim (Natural'Image (Natural (Errors.Length)), Ada.Strings.Left)
              & " error(s): " & Book_Typ & " has unresolved tokens");
         Ok := False;
         return;
      end if;

      if Shell.Run ("command -v typst >/dev/null 2>&1") /= 0 then
         Err ("missing typst (needed to compile the HTML - install typst-cli)");
         Ok := False;
         return;
      end if;
      if Shell.Run ("typst compile --features html --format html "
                    & Sh_Quote (Book_Typ) & " "
                    & Sh_Quote (To_String (C.Html))) /= 0
      then
         Err ("typst failed to compile " & Book_Typ
              & " (its HTML export needs a recent typst-cli)");
         Ok := False;
         return;
      end if;
      Msg ("built " & To_String (C.Html));
      Ok := True;
   end Run_Html;

   procedure Run_Cover (C : Run_Config; Ok : out Boolean) is
      Updated : Boolean;
   begin
      Cover_Skipped := False;
      if not Ada.Directories.Exists (To_String (C.Cover_Src)) then
         Err ("missing " & To_String (C.Cover_Src) & " (needed to build the cover) — skipping cover");
         Cover_Skipped := True;
         Ok := False;
         return;
      end if;
      if not Ada.Directories.Exists (To_String (C.Pdf)) then
         Err ("missing " & To_String (C.Pdf) & " (needed for the cover spine) — skipping cover");
         Cover_Skipped := True;
         Ok := False;
         return;
      end if;

      begin
         Updated := Spine.Update (To_String (C.Pdf), To_String (C.Cover_Src));
      exception
         when E : Spine.Spine_Error =>
            Err (Ada.Exceptions.Exception_Message (E) & " — skipping cover");
            Ok := False;
            return;
      end;
      if not Updated then
         Warn ("no #let sw line in " & To_String (C.Cover_Src)
               & " — spine width left unchanged");
      end if;

      if Shell.Run ("command -v typst >/dev/null 2>&1") /= 0 then
         Err ("missing typst (needed to compile the cover — install typst-cli)");
         Ok := False;
         return;
      end if;
      if Shell.Run ("typst compile " & Sh_Quote (To_String (C.Cover_Src)) & " "
                    & Sh_Quote (To_String (C.Cover_Out))) /= 0
      then
         Err ("typst failed to compile " & To_String (C.Cover_Src));
         Ok := False;
         return;
      end if;
      Msg ("built " & To_String (C.Cover_Out));
      Ok := True;
   end Run_Cover;

   procedure Run_Number_Map (C : Run_Config; Ok : out Boolean) is
   begin
      begin
         if C.Is_Set then
            --  the whole set in one map, and each volume's own
            Build.Write_Number_Map_Only (To_String (C.Outline), To_String (C.Number_Map));
            Msg ("wrote " & To_String (C.Number_Map));
            for V of C.Vols loop
               declare
                  Vc : constant Run_Config := For_Volume (C, To_String (V.Uuid));
               begin
                  Build.Write_Number_Map_Volume
                    (To_String (C.Outline), To_String (Vc.Number_Map), To_String (V.Uuid));
                  Msg ("wrote " & To_String (Vc.Number_Map));
               end;
            end loop;
            Ok := True;
            return;
         end if;
         Build.Write_Number_Map_Only (To_String (C.Outline), To_String (C.Number_Map));
      exception
         when E : others =>
            Err (Ada.Exceptions.Exception_Message (E));
            Ok := False;
            return;
      end;
      Msg ("wrote " & To_String (C.Number_Map));
      Ok := True;
   end Run_Number_Map;

   procedure Run_Check (C : Run_Config; Ok : out Boolean) is
      Errors   : Materialize.Error_List;
      Warnings : Materialize.Error_List;
      Res      : Build.Check_Result;
   begin
      begin
         Res := Build.Check_Book (Request_Of (C, "", "book.typ", False), Errors, Warnings);
      exception
         when E : others =>
            Err (Ada.Exceptions.Exception_Message (E));
            Ok := False;
            return;
      end;

      Print_Problems (Errors, Warnings);

      Msg ("Preflight: "
        & Ada.Strings.Fixed.Trim (Natural'Image (Res.Matched), Ada.Strings.Left)
        & " outline entries matched, "
        & Ada.Strings.Fixed.Trim (Natural'Image (Res.Missing), Ada.Strings.Left)
        & " entries without files, "
        & Ada.Strings.Fixed.Trim (Natural'Image (Res.Unmatched), Ada.Strings.Left)
        & " unmatched files, "
        & Ada.Strings.Fixed.Trim (Natural'Image (Res.Rows), Ada.Strings.Left)
        & " outline rows.");

      if Natural (Errors.Length) /= 0 then
         Err (Ada.Strings.Fixed.Trim (Natural'Image (Natural (Errors.Length)), Ada.Strings.Left)
              & " error(s) — check failed.");
         Ok := False;
      else
         Msg ("All tokens resolved successfully.");
         Ok := True;
      end if;
   end Run_Check;

   procedure Run_Uuid (C : Run_Config; Ok : out Boolean) is
      Prefix : constant String :=
        (if Ada.Command_Line.Argument_Count >= 2
         then Ada.Command_Line.Argument (2) else "");
      Best : Unbounded_String;
   begin
      if Prefix'Length > 0
        and then not (Prefix'Length = 1 and then Prefix (Prefix'First) in 'c' | 'p' | 'd' | 'n' | 'u' | 's' | 'v' | 'f')
      then
         raise Usage_Error with "uuid takes one prefix, one of c p d n u s v f, not '" & Prefix & "'";
      end if;
      --  the next free number over the sources of every volume
      if C.Is_Set then
         for V of C.Vols loop
            declare
               U : constant String := Build.Next_Uuid (To_String (C.Outline), To_String (V.Src_Dir));
            begin
               if U'Length > Length (Best) or else (U'Length = Length (Best) and then U > To_String (Best)) then
                  Best := To_Unbounded_String (U);
               end if;
            end;
         end loop;
      else
         Best := To_Unbounded_String (Build.Next_Uuid (To_String (C.Outline), To_String (C.Src)));
      end if;
      if Prefix'Length = 1 then
         Put_Line (Prefix & ":" & To_String (Best));
      else
         Put_Line (To_String (Best));
      end if;
      Ok := True;
   exception
      when Usage_Error =>
         raise;
      when E : others =>
         Err (Ada.Exceptions.Exception_Message (E));
         Ok := False;
   end Run_Uuid;

   procedure Run_Readme (C : Run_Config; Ok : out Boolean) is
   begin
      begin
         Readme.Write_Readme
           (To_String (C.Description), To_String (C.Src), To_String (C.Slug), To_String (C.Readme_Out),
            To_String (C.Filemap));
      exception
         when E : Readme.Readme_Error =>
            Err (Ada.Exceptions.Exception_Message (E));
            Ok := False;
            return;
         when E : others =>
            Err (Ada.Exceptions.Exception_Message (E));
            Ok := False;
            return;
      end;
      Msg ("wrote " & To_String (C.Readme_Out));
      Ok := True;
   end Run_Readme;

   --  the plain Markdown copy: every token resolved to its real number, no page markers, no raw Typst, no table
   --  splitting; it fails (exit 1) on anything that does not resolve
   procedure Run_Markdown (C : Run_Config; Ok : out Boolean) is
      Errors   : Materialize.Error_List;
      Warnings : Materialize.Error_List;
      function Same (A, B : String) return Boolean is
      begin
         return Ada.Directories.Exists (A) and then Ada.Directories.Exists (B)
           and then Ada.Directories.Full_Name (A) = Ada.Directories.Full_Name (B);
      end Same;
   begin
      if Same (To_String (C.Md_Out), To_String (C.Src)) then
         Err ("the Markdown output directory " & To_String (C.Md_Out) & " is the source directory; use --md-out");
         Ok := False;
         return;
      end if;
      begin
         Build.Render_Book (Request_Of (C, "", "", True), Errors, Warnings);
      exception
         when E : others =>
            Err (Ada.Exceptions.Exception_Message (E));
            Ok := False;
            return;
      end;
      Print_Problems (Errors, Warnings);
      if Natural (Errors.Length) /= 0 then
         Err (Ada.Strings.Fixed.Trim (Natural'Image (Natural (Errors.Length)), Ada.Strings.Left)
              & " error(s): the Markdown in " & To_String (C.Md_Out) & " is not complete");
         Ok := False;
         return;
      end if;
      Msg ("wrote " & To_String (C.Md_Out));
      Ok := True;
   end Run_Markdown;

   -- ── main ────────────────────────────────────────────────────────────────

   type Stage_Proc is access procedure (C : Run_Config; Ok : out Boolean);

   --  Run a stage for the book, or for each volume of a set in turn (--volume ID-or-SLUG for one); all of them
   --  are run even when one fails, and the result is Ok only when every one is.
   procedure For_Each (Proc : Stage_Proc; C : Run_Config; Ok : out Boolean) is
      One : constant String := Argument_Value ("volume", "");
      Found : Boolean := False;
   begin
      Ok := True;
      if not C.Is_Set then
         if One /= "" then
            raise Usage_Error with "--volume: the outline has no volumes";
         end if;
         Proc (C, Ok);
         return;
      end if;
      for V of C.Vols loop
         if One = "" or else One = To_String (V.Uuid) or else One = To_String (V.Slug) then
            declare
               This : Boolean;
            begin
               Found := True;
               Proc (For_Volume (C, To_String (V.Uuid)), This);
               Ok := Ok and then This;
            end;
         end if;
      end loop;
      if not Found then
         raise Usage_Error with "--volume " & One & ": no such volume";
      end if;
   end For_Each;

   --  the whole build of a set: every volume's typst stage, then every PDF; while a page reference points
   --  into another volume the pages are read from the page maps of the pass before, so the pass is repeated
   --  until the page maps stop changing (a reference to a page that is itself moved by the digits of the
   --  reference converges in a pass or two; five passes without settling is an error)
   procedure Build_Set (C : Run_Config; Ok : out Boolean) is
      Max_Passes : constant := 5;
      Pass : Natural := 0;
      Cover_Ok : Boolean;
   begin
      Ok := True;
      loop
         Pass := Pass + 1;
         Pages_Changed := False;
         Tokens.Reset_Foreign_Page_Refs;
         Quiet_Pending := Pass < Max_Passes;
         declare
            Typst_Ok, Pdf_Ok : Boolean;
         begin
            For_Each (Run_Typst'Access, C, Typst_Ok);
            if not Typst_Ok then
               Ok := False;
               return;
            end if;
            For_Each (Run_Pdf'Access, C, Pdf_Ok);
            if not Pdf_Ok then
               Ok := False;
               return;
            end if;
         end;
         exit when Tokens.Foreign_Page_Refs = 0 or else not Pages_Changed;
         if Pass >= Max_Passes then
            Err ("the page numbers of the volumes did not settle after" & Natural'Image (Max_Passes)
                 & " passes (a page reference to another volume moves the page it is on)");
            Ok := False;
            return;
         end if;
         Msg ("page maps changed: building the volumes again (pass" & Natural'Image (Pass + 1) & ")");
      end loop;
      Quiet_Pending := False;
      For_Each (Run_Cover'Access, C, Cover_Ok);
      --  a skipped cover is not a failure, a cover that failed to compile is
      Ok := Cover_Ok or else Cover_Skipped;
   end Build_Set;

   Sub    : Stage;
   Ok     : Boolean := True;

begin
   if Ada.Command_Line.Argument_Count >= 1
     and then (Ada.Command_Line.Argument (1) = "-h"
               or else Ada.Command_Line.Argument (1) = "--help")
   then
      Usage;
      return;
   end if;

   begin
      Sub := Subcommand;
      Check_Usage (Sub);
      if Has_Flag ("help") then
         Usage;
         return;
      end if;
   exception
      when E : Usage_Error =>
         Err ("usage: " & Ada.Exceptions.Exception_Message (E) & " (try buildabook --help)");
         Ada.Command_Line.Set_Exit_Status (Exit_Usage);
         return;
   end;

   declare
      C : Run_Config;
   begin
      C := Load_Config;
      begin
         if Sub /= S_Readme or else True then
            Detect_Set (C);
         end if;
      exception
         when others =>
            null;      --  the stage reports a bad outline itself
      end;
      case Sub is
         when S_Typst =>
            For_Each (Run_Typst'Access, C, Ok);
            if Ok and then C.Is_Set and then Argument_Value ("volume", "") = "" then
               begin
                  Build.Write_Number_Map_Only (To_String (C.Outline), To_String (C.Number_Map));
               exception
                  when E : others =>
                     Err (Ada.Exceptions.Exception_Message (E));
                     Ok := False;
               end;
            end if;
         when S_Pdf =>
            For_Each (Run_Pdf'Access, C, Ok);
         when S_Html =>
            For_Each (Run_Html'Access, C, Ok);
         when S_Cover =>
            For_Each (Run_Cover'Access, C, Ok);
         when S_Check =>
            Run_Check (C, Ok);
         when S_Number_Map =>
            Run_Number_Map (C, Ok);
         when S_Uuid =>
            Run_Uuid (C, Ok);
         when S_Readme =>
            For_Each (Run_Readme'Access, C, Ok);
         when S_Markdown =>
            For_Each (Run_Markdown'Access, C, Ok);
         when S_All =>
            --  default: build what it can, in order, each stage guarded by the
            --  previous stage's output so a failure never cascades.
            if C.Is_Set then
               Build_Set (C, Ok);
               if Ok then
                  begin
                     Build.Write_Number_Map_Only (To_String (C.Outline), To_String (C.Number_Map));
                  exception
                     when E : others =>
                        Err (Ada.Exceptions.Exception_Message (E));
                        Ok := False;
                  end;
               end if;
            else
               declare
                  Typst_Ok, Pdf_Ok, Cover_Ok : Boolean;
               begin
                  Run_Typst (C, Typst_Ok);
                  Ok := Typst_Ok;
                  if Typst_Ok then
                     Run_Pdf (C, Pdf_Ok);
                     Ok := Pdf_Ok;
                     if Pdf_Ok then
                        Run_Cover (C, Cover_Ok);
                        Ok := Cover_Ok or else Cover_Skipped;
                     end if;
                  end if;
               end;
            end if;
      end case;
      Ada.Command_Line.Set_Exit_Status (if Ok then Exit_Ok else Exit_Error);
   exception
      when E : Config.Config_Error =>
         Err (Ada.Exceptions.Exception_Message (E));
         Ada.Command_Line.Set_Exit_Status (Exit_Error);
      when E : Usage_Error =>
         Err ("usage: " & Ada.Exceptions.Exception_Message (E) & " (try buildabook --help)");
         Ada.Command_Line.Set_Exit_Status (Exit_Usage);
      when E : others =>
         Err (Ada.Exceptions.Exception_Message (E));
         Ada.Command_Line.Set_Exit_Status (Exit_Error);
   end;
end Buildabook_Cli;
