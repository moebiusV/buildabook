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

with Ada.Containers.Vectors;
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
with Titles;
with Tokens;
with Set_Templates;
with GNAT.OS_Lib;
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
      Print      : Spine.Print_Spec;   -- the print settings: the print block, the flags over it
      Watermark  : Unbounded_String;   -- Typst laid over every interior page, "" = none
      Full_Out   : Unbounded_String;   -- the cover and the book in one PDF (buildabook full)
      Description : Unbounded_String;  -- the readme's header file
      Readme_Out : Unbounded_String;
      Md_Out     : Unbounded_String;   -- the plain Markdown copy
      Literal_Code : Boolean := False;
      --  a set of volumes: Volume is the uuid of the volume this configuration is for, Vols names them all
      Is_Set     : Boolean := False;
      Volume     : Unbounded_String;
      Base_Out   : Unbounded_String;   -- the out directory of the whole book (the volumes have subdirectories)
      Vols       : Build.Volume_Vectors.Vector;
      Cfg_All    : Config.Book_Config;   -- everything book.conf says (the set block, the volumes)
      Jobs       : Positive := 1;        -- volumes built at the same time
      Registry   : Unbounded_String;     -- the pre-scan of the set, written once by Make_Registry (--registry for a child run)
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

   type Stage is (S_Typst, S_Pdf, S_Html, S_Cover, S_Full, S_Check, S_Number_Map, S_Uuid, S_Readme, S_Markdown, S_Set, S_Titles, S_Rename, S_All);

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
            elsif A = "full" then
               return S_Full;
            elsif A = "check" then
               return S_Check;
            elsif A = "number-map" then
               return S_Number_Map;
            elsif A = "uuid" then
               return S_Uuid;
            elsif A = "titles" then
               return S_Titles;
            elsif A = "rename" then
               return S_Rename;
            elsif A = "readme" then
               return S_Readme;
            elsif A = "markdown" then
               return S_Markdown;
            elsif A = "set" then
               return S_Set;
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
         new String'("cover-src"), new String'("cover"), new String'("printer"), new String'("paper"), new String'("binding"), new String'("trim"), new String'("full"), new String'("description"),
         new String'("readme"), new String'("md-out"), new String'("volume"), new String'("jobs"), new String'("registry")];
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
                  if Name = "help" or else Name = "literal-code" or else Name = "print-set-template"
                    or else Name = "print-set-html-template" or else Name = "quiet-pages" or else Name = "with-html" or else Name = "with-full"
                    or else Name = "no-watermark" or else Name = "dry-run" or else Name = "force"
                  then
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
      if Positionals > (if Sub in S_Uuid | S_Rename then 2 else 0) then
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

      function Print_Settings return Spine.Print_Spec is
         P : Spine.Print_Spec := Cfg.Print;
         procedure Over (Field : in out Unbounded_String; Flag : String; Older : Unbounded_String) is
         begin
            if Has_Flag (Flag) then
               Field := To_Unbounded_String (Argument_Value (Flag, ""));
            elsif Length (Field) = 0 then
               Field := Older;
            end if;
         end Over;
      begin
         Over (P.Printer, "printer", Cfg.Cover_Printer);
         Over (P.Paper, "paper", Cfg.Cover_Paper);
         Over (P.Binding, "binding", Null_Unbounded_String);
         Over (P.Trim, "trim", Null_Unbounded_String);
         P.Full := Cfg.Print_Present or else Has_Flag ("binding") or else Has_Flag ("trim");
         return P;
      end Print_Settings;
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
         Print      => Print_Settings,
         Watermark  => (if Has_Flag ("no-watermark") then Null_Unbounded_String else Cfg.Watermark),
         Full_Out   => To_Unbounded_String (V ("full", "", Slug & "-full.pdf")),
         Description => To_Unbounded_String (Argument_Value ("description", "DESCRIPTION.md")),
         Readme_Out => To_Unbounded_String (Argument_Value ("readme", "README.md")),
         Md_Out     => To_Unbounded_String (V ("md-out", To_String (Cfg.Markdown_Out), "rendered-md")),
         Literal_Code => Has_Flag ("literal-code") or else To_String (Cfg.Literal_Code) in "yes" | "true" | "on" | "1",
         Is_Set     => False,
         Volume     => Null_Unbounded_String,
         Base_Out   => To_Unbounded_String (V ("out", To_String (Cfg.Out_Dir), "rendered")),
         Vols       => <>,
         Cfg_All    => Cfg,
         Jobs       => Positive'Max (1, Positive'Value (Argument_Value ("jobs", "4"))),
         Registry   => To_Unbounded_String (Argument_Value ("registry", "")));
   exception
      when Constraint_Error =>
         raise Usage_Error with "--jobs takes a number";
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
      --  the volumes: from the registry a run was given (a child run: no need to parse the outline again), else from the outline
      declare
         Found : Build.Volume_Vectors.Vector;
      begin
         if Length (C.Registry) > 0 and then Ada.Directories.Exists (To_String (C.Registry)) then
            Found := Build.Registry_Volumes (To_String (C.Registry));
         elsif Ada.Directories.Exists (To_String (C.Outline)) then
            declare
               O : constant Outline.Outline_Type := Build.Parse_Outline (To_String (C.Outline));
            begin
               if O.Has_Volumes then
                  for E of O.Rows loop
                     if E.K = Outline.Volume then
                        Found.Append (Build.Volume_Source'
                          (Uuid => E.Uuid, Src_Dir => Null_Unbounded_String, Slug => Null_Unbounded_String,
                           Title => E.Title, Label => To_Unbounded_String (Outline.Display (E))));
                     end if;
                  end loop;
               end if;
            end;
         end if;
         if Found.Is_Empty then
            return;
         end if;
         C.Is_Set := True;
         for V of Found loop
            declare
               Src  : Unbounded_String := C.Src;
               Slug : Unbounded_String := C.Slug & "-" & V.Uuid;
            begin
               for Vc of Vcfg loop
                  if Vc.Uuid = V.Uuid then
                     if Length (Vc.Src) > 0 then
                        Src := Vc.Src;
                     end if;
                     if Length (Vc.Slug) > 0 then
                        Slug := Vc.Slug;
                     end if;
                  end if;
               end loop;
               C.Vols.Append (Build.Volume_Source'(Uuid => V.Uuid, Src_Dir => Src, Slug => Slug, Title => V.Title, Label => V.Label));
            end;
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
      R.Full_Out := To_Unbounded_String (To_String (Slug) & "-full.pdf");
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

   --  text for a Typst string literal or a content block: no markup characters
   function Typst_Text (S : String) return String is
      B : Unbounded_String;
   begin
      for Ch of S loop
         if Ch in '\' | '#' | '$' | '*' | '_' | '`' | '@' | '<' | '[' | ']' | '"' | '~' | '=' | '-' | '+' | '/' then
            Append (B, '\');
         end if;
         Append (B, Ch);
      end loop;
      return To_String (B);
   end Typst_Text;

   function Typst_Str (S : String) return String is
      B : Unbounded_String := To_Unbounded_String ("""");
   begin
      for Ch of S loop
         if Ch = '\' or else Ch = '"' then
            Append (B, '\');
         end if;
         Append (B, Ch);
      end loop;
      Append (B, '"');
      return To_String (B);
   end Typst_Str;

   function Set_Title_Of (C : Run_Config) return String is
   begin
      return (if Length (C.Cfg_All.Set_Title) > 0 then To_String (C.Cfg_All.Set_Title)
              elsif Length (C.Cfg_All.Title) > 0 then To_String (C.Cfg_All.Title) else To_String (C.Slug));
   end Set_Title_Of;

   function Volume_Display (C : Run_Config; Uuid : String) return String is
   begin
      for V of C.Vols loop
         if To_String (V.Uuid) = Uuid then
            return To_String (V.Label);
         end if;
      end loop;
      return "";
   end Volume_Display;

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
      Q.Registry_Path := C.Registry;
      Q.Notes_Per_Volume := To_String (C.Cfg_All.Notes_Numbering) = "volume";
      Q.Cite_Numbered := To_String (C.Cfg_All.Cite_Style) = "numbered";
      Q.Cf_Label := C.Cfg_All.Cf_Label;
      Q.Page_Word := C.Cfg_All.Page_Word;
      Q.Xref_Pages := To_String (C.Cfg_All.Xref_Pages) in "yes" | "true" | "on";
      if C.Is_Set and then not Plain and then To_String (C.Cfg_All.Set_Half_Title) in "yes" | "true" | "on" then
         for V of C.Vols loop
            if V.Uuid = C.Volume then
               Q.Half_Title := To_Unbounded_String
                 ("#page(numbering: none)[#align(center + horizon)[#text(size: 1.5em)[" & Typst_Text (Set_Title_Of (C))
                  & "] #v(1.2em) #text(size: 1.2em)[" & Typst_Text (Volume_Display (C, To_String (V.Uuid)))
                  & "] #linebreak() #text(size: 1.2em, style: ""italic"")[" & Typst_Text (To_String (V.Title)) & "]]]");
            end if;
         end loop;
      end if;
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
      Put_Line ("Usage: buildabook [subcommand] [options]        (man buildabook)");
      New_Line;
      Put_Line ("With no subcommand: typst, then pdf, then cover (a set of volumes: every volume, then the set page).");
      Put_Line ("  typst       render rendered/book.typ + number_map.csv from outline.txt");
      Put_Line ("  pdf         compile rendered/book.typ to a PDF");
      Put_Line ("  html        render the book with the HTML template and compile it to one HTML file");
      Put_Line ("  cover       update the cover spine and compile cover.typ");
      Put_Line ("  full        the cover and the book in one PDF: front cover, the book, back cover");
      Put_Line ("              (the default build keeps them apart, the cover as one spread for the printer)");
      Put_Line ("  check       validate outline + filemap + tokens, emit nothing");
      Put_Line ("  number-map  write number_map.csv only");
      Put_Line ("  markdown    resolve every token, write plain Markdown (no page markers, no raw Typst)");
      Put_Line ("  uuid [c|p|d|n|u|s|v|f [slug]]  print the next free UUID (prefixed, slugged)");
      Put_Line ("  titles      make the titles of the outline and the headings agree (--dry-run: only say what)");
      Put_Line ("  rename OLD NEW  rename a [[#name]] and every citation of it");
      Put_Line ("  readme      rebuild README.md from DESCRIPTION.md + .desc sidecars");
      Put_Line ("  set         the title page of a set of volumes (--with-html: and as HTML)");
      New_Line;
      Put_Line ("Each stage reports what is missing and what it needs, and a");
      Put_Line ("a stage that fails stops the run; no cover.typ just means the cover");
      Put_Line ("is skipped.");
      New_Line;
      Put_Line ("Options (all optional):");
      Put_Line ("  --force             build although the titles lint fails (see the titles subcommand)");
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
      Put_Line ("  --printer NAME      spine formula: lulu, kdp, rapido, sureprint (default pages/399)");
      Put_Line ("  --paper NAME        cream (default), white");
      Put_Line ("  --binding NAME      paperback (default), hardcover, dust-jacket");
      Put_Line ("  --trim WxH          trim size, e.g. 6x9 or 148x210mm (pages and cover)");
      Put_Line ("  --no-watermark      leave out the watermark { } of book.conf");
      Put_Line ("  --full PATH         combined cover + book PDF (default <slug>-full.pdf)");
      Put_Line ("  --with-full         also build the combined PDF in the default run");
      Put_Line ("  --description PATH  book header for the readme (default DESCRIPTION.md)");
      Put_Line ("  --readme PATH       readme output (default README.md)");
      Put_Line ("  --md-out DIR        plain Markdown output (default rendered-md)");
      Put_Line ("  --literal-code      leave [[ ]] in fenced code and code spans as it is");
      Put_Line ("  --volume NAME       a set of volumes: this volume only (slug or UUID)");
      Put_Line ("  --jobs N            a set of volumes: N volumes at a time (default 4)");
      Put_Line ("  --with-html         set: the title page as HTML too");
      Put_Line ("  --dry-run           titles: say what would change, write nothing");
      Put_Line ("  --print-set-template, --print-set-html-template   set: print the built-in template");
      New_Line;
      Put_Line ("Exit status: 0 success; 1 an error in the book or the build; 2 a usage error.");
   end Usage;

   -- ── stages ───────────────────────────────────────────────────────────────

   --  set by Run_Pdf / Run_Typst for the build of a set of volumes
   Pages_Changed : Boolean := False;       -- a page map was written that differs from the one before
   Cover_Skipped : Boolean := False;       -- the cover was skipped (no cover source or no PDF): not a failure
   Quiet_Pending : Boolean := False;       -- do not warn about pages of other volumes that are not known yet

   procedure Print_Problems (Errors, Warnings : Materialize.Error_List) is
      Pending : Natural := 0;       -- warnings about page numbers that are not known yet: there can be tens of thousands
   begin
      for I in 1 .. Natural (Warnings.Length) loop
         declare
            W : constant String := To_String (Warnings (I));
         begin
            if Ada.Strings.Fixed.Index (W, "not known yet") /= 0 then
               Pending := Pending + 1;
               if not (Quiet_Pending or else Has_Flag ("quiet-pages")) and then Pending <= 3 then
                  Warn (W);
               end if;
            else
               Warn (W);
            end if;
         end;
      end loop;
      if Pending > 3 and then not (Quiet_Pending or else Has_Flag ("quiet-pages")) then
         Warn (Natural'Image (Pending - 3) & " more page numbers not known yet (the PDFs have not been built)");
      end if;
      for I in 1 .. Natural (Errors.Length) loop
         Err (To_String (Errors (I)));
      end loop;
   end Print_Problems;

   function Inches (N : Integer) return String is
      A    : constant Natural := abs N;
      Frac : constant String := Ada.Strings.Fixed.Trim (Natural'Image (1000 + A mod 1000), Ada.Strings.Left);
   begin
      return (if N < 0 then "-" else "")
        & Ada.Strings.Fixed.Trim (Natural'Image (A / 1000), Ada.Strings.Left)
        & "." & Frac (Frac'First + 1 .. Frac'First + 3) & "in";
   end Inches;

   --  The watermark as a page foreground, ahead of the template: its own `set page` rules do not name the
   --  foreground, so every page has it.
   function Watermark_Rule (C : Run_Config) return String is
   begin
      if Length (C.Watermark) = 0 then
         return "";
      end if;
      return "#set page(foreground: [" & ASCII.LF & To_String (C.Watermark) & ASCII.LF & "])" & ASCII.LF;
   end Watermark_Rule;

   --  book.typ as the template made it, then the trim size and the watermark of book.conf.
   procedure Finish_Book_Typ (C : Run_Config; Path : String) is
      T : Files.Text;

      --  replace the line "#let Name = ..." of the template
      procedure Set (Name : String; Value : Long_Float) is
         Key  : constant String := "#let " & Name & " =";
         From : constant Natural := Index (T, Key);
         To   : Natural;
      begin
         if From = 0 or else (From > 1 and then Element (T, From - 1) /= ASCII.LF) then
            if abs (Value - (if Name = "trim-width" then 6.0 else 9.0)) > 0.0005 then
               raise Build.Build_Error with
                 "trim " & To_String (C.Print.Trim) & ": the template has no `" & Key & "` line to set";
            end if;
            return;
         end if;
         To := Index (T, String'(1 => ASCII.LF), From);
         Replace_Slice (T, From, (if To = 0 then Length (T) else To - 1),
                        Key & " " & Inches (Integer (Long_Float'Rounding (Value * 1000.0))));
      end Set;
   begin
      if Length (C.Watermark) = 0 and then Length (C.Print.Trim) = 0 then
         return;
      end if;
      T := Files.Read_Text (Path);
      if Length (C.Print.Trim) > 0 then
         declare
            W, H : Long_Float;
         begin
            Spine.Parse_Size (To_String (C.Print.Trim), W, H);
            Set ("trim-width", W);
            Set ("trim-height", H);
         end;
      end if;
      Insert (T, 1, Watermark_Rule (C));
      Files.Write_Text (Path, T);
   end Finish_Book_Typ;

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
      if C.Is_Set then
         --  how many references of this volume depend on page maps (the set build repeats while they move)
         Files.Write (To_String (C.Base_Out) & "/" & To_String (C.Slug) & ".foreign",
                      Ada.Strings.Fixed.Trim (Natural'Image (Tokens.Foreign_Page_Refs), Ada.Strings.Left));
         Tokens.Reset_Foreign_Page_Refs;
      end if;
      if Natural (Errors.Length) /= 0 then
         --  the book was written, with [[ERROR:...]] where a token did not resolve, but it is not a book
         Err (Ada.Strings.Fixed.Trim (Natural'Image (Natural (Errors.Length)), Ada.Strings.Left)
              & " error(s): " & To_String (C.Out_Dir) & "/book.typ has unresolved tokens");
         Ok := False;
         return;
      end if;
      begin
         Finish_Book_Typ (C, To_String (C.Out_Dir) & "/book.typ");
      exception
         when E : others =>
            Err (Ada.Exceptions.Exception_Message (E));
            Ok := False;
            return;
      end;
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
         Updated := Spine.Update (To_String (C.Pdf), To_String (C.Cover_Src), C.Print);
         if Length (C.Print.Finish) > 0 or else Length (C.Print.Stock) > 0 then
            Msg ("order with: " & (if Length (C.Print.Stock) > 0 then "cover stock " & To_String (C.Print.Stock) & "  " else "")
                 & (if Length (C.Print.Finish) > 0 then "finish " & To_String (C.Print.Finish) else ""));
         end if;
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


   --  the value of a "#let NAME = 1.25in" line of the cover source, in thousandths of an inch; -1 if not found
   function Thousandths (Text, Name : String) return Integer is
      Key : constant String := "#let " & Name & " =";
      P   : constant Natural := Ada.Strings.Fixed.Index (Text, Key);
      Q, R : Natural;
   begin
      if P = 0 then
         return -1;
      end if;
      Q := P + Key'Length;
      while Q <= Text'Last and then Text (Q) = ' ' loop
         Q := Q + 1;
      end loop;
      R := Q;
      while R <= Text'Last and then (Text (R) in '0' .. '9' or else Text (R) = '.') loop
         R := R + 1;
      end loop;
      if R = Q or else R + 1 > Text'Last or else Text (R .. R + 1) /= "in" then
         return -1;
      end if;
      return Integer (Long_Float'Rounding (Long_Float'Value (Text (Q .. R - 1)) * 1000.0));
   exception
      when others => return -1;
   end Thousandths;


   --  One PDF with the cover and the book: the front cover, the book's pages, the back cover.  The
   --  printer's cover (one wide spread: back, spine, front) and the book PDF stay as they are; this is
   --  a third file, cut from them at trim size, for reading and sharing.  The book PDF is the primary
   --  input of qpdf, so its outline, links and page labels carry over.
   procedure Run_Full (C : Run_Config; Ok : out Boolean) is
      Cover    : constant String := To_String (C.Cover_Out);
      Wrap     : constant String := Dir_Of (Cover) & ".buildabook-panels.typ";
      Panels   : constant String := Dir_Of (Cover) & ".buildabook-panels.pdf";
      Cover_Ok : Boolean;
   begin
      Run_Cover (C, Cover_Ok);
      if not Cover_Ok then
         Ok := False;
         return;
      end if;
      if Shell.Run ("command -v qpdf >/dev/null 2>&1") /= 0 then
         Err ("missing qpdf (needed to join the cover and the book — install qpdf)");
         Ok := False;
         return;
      end if;
      declare
         Src : constant String := Files.Read (To_String (C.Cover_Src));
         Tw  : constant Integer := Thousandths (Src, "tw");
         Th  : constant Integer := Thousandths (Src, "th");
         Bd  : constant Integer := Thousandths (Src, "bd");
         Sw  : constant Integer := Thousandths (Src, "sw");
         Fl  : constant Integer := Integer'Max (0, Thousandths (Src, "fl"));
         W   : constant Integer := 2 * (Tw + Fl) + Sw + 2 * Bd;
         Img : constant String := "image(""" & Base_Of (Cover) & """, width: " & Inches (W) & ")";
      begin
         if Tw < 0 or else Th < 0 or else Bd < 0 or else Sw < 0 then
            Err ("cannot read tw, th, bd and sw (in inches) from " & To_String (C.Cover_Src)
                 & " — needed to cut the cover into pages");
            Ok := False;
            return;
         end if;
         Files.Write
           (Wrap,
            "#set page(width: " & Inches (Tw) & ", height: " & Inches (Th) & ", margin: 0pt)" & ASCII.LF
            & "#place(top + left, dx: " & Inches (-(Bd + Fl + Tw + Sw)) & ", dy: " & Inches (-Bd) & ", " & Img & ")" & ASCII.LF
            & "#pagebreak()" & ASCII.LF
            & "#place(top + left, dx: " & Inches (-(Bd + Fl)) & ", dy: " & Inches (-Bd) & ", " & Img & ")" & ASCII.LF);
      end;
      if Shell.Run ("typst compile " & Sh_Quote (Wrap) & " " & Sh_Quote (Panels)) /= 0 then
         Err ("typst failed to cut the cover into pages");
         Ok := False;
         Ada.Directories.Delete_File (Wrap);
         return;
      end if;
      declare
         Rc : constant Integer :=
           Shell.Run ("qpdf " & Sh_Quote (To_String (C.Pdf)) & " --pages " & Sh_Quote (Panels) & " 1 . "
                      & Sh_Quote (Panels) & " 2 -- " & Sh_Quote (To_String (C.Full_Out)));
      begin
         Ada.Directories.Delete_File (Wrap);
         Ada.Directories.Delete_File (Panels);
         if Rc /= 0 then
            Err ("qpdf failed to join the cover and " & To_String (C.Pdf));
            Ok := False;
            return;
         end if;
      end;
      Msg ("built " & To_String (C.Full_Out));
      Ok := True;
   end Run_Full;

   procedure Run_Number_Map (C : Run_Config; Ok : out Boolean) is
   begin
      begin
         if C.Is_Set then
            --  the whole set in one map, and each volume's own, from one parse of the outline
            declare
               Paths : Build.Path_Vectors.Vector;
            begin
               for V of C.Vols loop
                  Paths.Append (For_Volume (C, To_String (V.Uuid)).Number_Map);
               end loop;
               Build.Write_Number_Maps (Request_Of (C, "", "book.typ", False), To_String (C.Number_Map), Paths);
               Msg ("wrote " & To_String (C.Number_Map));
               for P of Paths loop
                  Msg ("wrote " & To_String (P));
               end loop;
            end;
            Ok := True;
            return;
         end if;
         Build.Write_Number_Map_Titled (Request_Of (C, "", "book.typ", False), To_String (C.Number_Map));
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
      Slug : constant String :=
        (if Ada.Command_Line.Argument_Count >= 3 and then Ada.Command_Line.Argument (3) (Ada.Command_Line.Argument (3)'First) /= '-'
         then Ada.Command_Line.Argument (3) else "");
      Best : Unbounded_String;
   begin
      if Slug /= "" and then not Outline.Valid_Slug (Slug) then
         raise Usage_Error with "bad slug '" & Slug & "': lower-case letters and digits, joined by single '-'";
      end if;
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
         Put_Line (Prefix & ":" & To_String (Best) & (if Slug = "" then "" else "-" & Slug));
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

   --  buildabook rename OLD NEW: the definition of a name and every citation of it, in every chapter source.
   --  Nothing is written unless OLD is declared once and NEW is free.
   procedure Run_Rename (C : Run_Config; Ok : out Boolean) is
      package Name_Vectors is new Ada.Containers.Vectors (Positive, Unbounded_String);
      Sources : Name_Vectors.Vector;

      procedure Walk (Dir : String) is
         use Ada.Directories;
         Search : Search_Type;
         Ent    : Directory_Entry_Type;
      begin
         Start_Search (Search, Dir, "");
         while More_Entries (Search) loop
            Get_Next_Entry (Search, Ent);
            declare
               Name : constant String := Simple_Name (Ent);
            begin
               if Name'Length > 0 and then Name (Name'First) /= '.' then
                  if Kind (Ent) = Directory then
                     Walk (Full_Name (Ent));
                  elsif Name'Length > 3 and then Name (Name'Last - 2 .. Name'Last) = ".md" then
                     Sources.Append (To_Unbounded_String (Full_Name (Ent)));
                  end if;
               end if;
            end;
         end loop;
         End_Search (Search);
      end Walk;
   begin
      Ok := False;
      if Ada.Command_Line.Argument_Count < 3 then
         raise Usage_Error with "rename takes the old name and the new one: buildabook rename OLD NEW";
      end if;
      declare
         Old_Name : constant String := Ada.Command_Line.Argument (2);
         New_Name : constant String := Ada.Command_Line.Argument (3);
         Old_Defs, New_Defs, Files_Changed, Total : Natural := 0;
      begin
         if not Materialize.Valid_Name (Old_Name) or else not Materialize.Valid_Name (New_Name) then
            raise Usage_Error with "a name is lower-case letters, digits and '-', and is not an id";
         end if;
         if C.Is_Set then
            for V of C.Vols loop
               Walk (To_String (V.Src_Dir));
            end loop;
         else
            Walk (To_String (C.Src));
         end if;
         for F of Sources loop
            declare
               Text : constant String := Files.Read (To_String (F));
            begin
               if Ada.Strings.Fixed.Index (Text, "[[") > 0 then
                  for It of Materialize.Items_Of (Text, False) loop
                     if It.Is_Def and then To_String (It.Name) = Old_Name then
                        Old_Defs := Old_Defs + 1;
                     elsif It.Is_Def and then To_String (It.Name) = New_Name then
                        New_Defs := New_Defs + 1;
                     end if;
                  end loop;
               end if;
            exception
               when E : Materialize.Text_Error =>
                  raise Build.Build_Error with To_String (F) & ": " & Ada.Exceptions.Exception_Message (E);
            end;
         end loop;
         if Old_Defs /= 1 then
            Err ((if Old_Defs = 0 then "nothing declares [[#" & Old_Name & "]]"
                  else "[[#" & Old_Name & "]] is declared more than once") & ": nothing was changed");
            return;
         end if;
         if New_Defs /= 0 then
            Err ("[[#" & New_Name & "]] is already declared: nothing was changed");
            return;
         end if;
         for F of Sources loop
            declare
               Path  : constant String := To_String (F);
               Count : Natural;
               Text  : constant Unbounded_String := Materialize.Rename (Files.Read (Path), Old_Name, New_Name, Count);
               Tmp   : constant String := Path & ".rename-new";
               Done  : Boolean;
            begin
               if Count > 0 then
                  Files.Write_Text (Tmp, Text);
                  GNAT.OS_Lib.Rename_File (Tmp, Path, Done);
                  if not Done then
                     Err ("cannot replace " & Path);
                     return;
                  end if;
                  Files_Changed := Files_Changed + 1;
                  Total := Total + Count;
               end if;
            end;
         end loop;
         Put_Line (Old_Name & " is now " & New_Name & ":" & Natural'Image (Total) & " places in"
                   & Natural'Image (Files_Changed) & " files");
         Ok := True;
      end;
   exception
      when Usage_Error =>
         raise;
      when E : others =>
         Err (Ada.Exceptions.Exception_Message (E));
         Ok := False;
   end Run_Rename;

   procedure Run_Readme (C : Run_Config; Ok : out Boolean) is
   begin
      begin
         Readme.Write_Readme
           (To_String (C.Description), To_String (C.Src), To_String (C.Slug), To_String (C.Readme_Out),
            To_String (C.Filemap), To_String (C.Outline), To_String (C.Volume));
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

   --  ── the title page of a set ───────────────────────────────────────────────────────────────────────

   --  the bindings of the template: the set block of book.conf and the volumes of the outline
   function Set_Bindings (C : Run_Config) return String is
      Cf : Config.Book_Config renames C.Cfg_All;
      O  : constant Outline.Outline_Type := Build.Titled_Outline (Request_Of (C, "", "book.typ", False));
      B  : Unbounded_String;
      First_Vol : Boolean := True;
   begin
      Append (B, "#let set-title = " & Typst_Str (Set_Title_Of (C)) & ASCII.LF);
      Append (B, "#let set-subtitle = " & Typst_Str (To_String (Cf.Set_Subtitle)) & ASCII.LF);
      Append (B, "#let set-author = " & Typst_Str
              (if Length (Cf.Set_Author) > 0 then To_String (Cf.Set_Author) else To_String (Cf.Author)) & ASCII.LF);
      Append (B, "#let set-year = " & Typst_Str
              (if Length (Cf.Set_Year) > 0 then To_String (Cf.Set_Year) else To_String (Cf.Year)) & ASCII.LF);
      Append (B, "#let set-contents = " & Typst_Str
              (if To_String (Cf.Set_Contents) = "chapters" then "chapters" else "volumes") & ASCII.LF);
      Append (B, "#let set-volumes = (" & ASCII.LF);
      for V of O.Rows loop
         if V.K = Outline.Volume then
            if not First_Vol then
               null;
            end if;
            First_Vol := False;
            declare
               Slug : Unbounded_String := To_Unbounded_String (To_String (C.Slug) & "-" & To_String (V.Uuid));
            begin
               for Vs of C.Vols loop
                  if Vs.Uuid = V.Uuid then
                     Slug := Vs.Slug;
                  end if;
               end loop;
               Append (B, "  (number: " & Natural'Image (V.N) & ", label: " & Typst_Str (Outline.Display (V))
                       & ", title: " & Typst_Str (To_String (V.Title)) & ", pdf: " & Typst_Str (To_String (Slug) & ".pdf")
                       & ", chapters: (");
            end;
            for E of O.Rows loop
               if E.Volume = V.Uuid and then E.K in Outline.Chapter | Outline.Part | Outline.Division | Outline.Front_Matter
                 and then E.Toc
               then
                  Append (B, "(" & Typst_Str (Outline.Display (E)) & ", " & Typst_Str (To_String (E.Title)) & "), ");
               end if;
            end loop;
            Append (B, ")),");
            Append (B, ASCII.LF);
         end if;
      end loop;
      Append (B, ")" & ASCII.LF);
      return To_String (B);
   end Set_Bindings;

   procedure Run_Set (C : Run_Config; Html : Boolean; Ok : out Boolean) is
      Cf   : Config.Book_Config renames C.Cfg_All;
      Slug : constant String := (if Length (Cf.Set_Slug) > 0 then To_String (Cf.Set_Slug) else To_String (C.Slug));
      Dir  : constant String := To_String (C.Base_Out) & "/set";
      Tmpl_Path : constant String :=
        (if Html then (if Length (Cf.Set_Html_Template) > 0 then To_String (Cf.Set_Html_Template)
                       elsif Ada.Directories.Exists ("book.set.html.typ") then "book.set.html.typ" else "")
         else (if Length (Cf.Set_Template) > 0 then To_String (Cf.Set_Template)
               elsif Ada.Directories.Exists ("book.set.typ") then "book.set.typ" else ""));
      Out_File : constant String := Slug & (if Html then ".html" else ".pdf");
   begin
      if not C.Is_Set then
         Err ("the set title page needs an outline with volumes (v: rows)");
         Ok := False;
         return;
      end if;
      if not Cf.Set_Present then
         Err ("no set block in book.conf (title, subtitle, author, year of the set): nothing to build");
         Ok := False;
         return;
      end if;
      if Tmpl_Path /= "" and then not Ada.Directories.Exists (Tmpl_Path) then
         Err ("missing " & Tmpl_Path & " (the template of the set title page)");
         Ok := False;
         return;
      end if;
      Ada.Directories.Create_Path (Dir);
      declare
         Book : constant String := Dir & (if Html then "/book-html.typ" else "/book.typ");
      begin
         Files.Write
           (Book, (if Html then "" else Watermark_Rule (C)) & Set_Bindings (C)
            & (if Tmpl_Path /= "" then Files.Read (Tmpl_Path)
               elsif Html then Set_Templates.Html_Template else Set_Templates.Pdf_Template));
         if Shell.Run ("command -v typst >/dev/null 2>&1") /= 0 then
            Err ("missing typst (needed to compile the set title page)");
            Ok := False;
            return;
         end if;
         if Shell.Run ("typst compile " & (if Html then "--features html --format html " else "")
                       & Sh_Quote (Book) & " " & Sh_Quote (Out_File)) /= 0
         then
            Err ("typst failed to compile " & Book);
            Ok := False;
            return;
         end if;
      end;
      Msg ("built " & Out_File);
      Ok := True;
   end Run_Set;

   procedure Run_Set_Pdf (C : Run_Config; Ok : out Boolean) is
   begin
      Run_Set (C, False, Ok);
   end Run_Set_Pdf;

   -- ── main ────────────────────────────────────────────────────────────────

   type Stage_Proc is access procedure (C : Run_Config; Ok : out Boolean);

   --  The command line of the volume's own run: this program, the stage, the arguments as given without
   --  --volume and --jobs, then --volume and --jobs 1.
   function Child_Command (Stage_Name : String; Volume : String; Registry : String) return String is
      Cmd : Unbounded_String := To_Unbounded_String (Sh_Quote (Ada.Command_Line.Command_Name) & " " & Stage_Name);
      I   : Positive := 1;
      First_Is_Sub : constant Boolean :=
        Ada.Command_Line.Argument_Count >= 1 and then Ada.Command_Line.Argument (1) (1) /= '-';
   begin
      if First_Is_Sub then
         I := 2;
      end if;
      while I <= Ada.Command_Line.Argument_Count loop
         declare
            A : constant String := Ada.Command_Line.Argument (I);
         begin
            if A = "--volume" or else A = "--jobs" then
               I := I + 1;
            elsif A'Length > 9 and then (A (A'First .. A'First + 8) = "--volume=" or else A (A'First .. A'First + 6) = "--jobs=") then
               null;
            else
               Append (Cmd, " " & Sh_Quote (A));
            end if;
         end;
         I := I + 1;
      end loop;
      Append (Cmd, " --volume " & Sh_Quote (Volume) & " --jobs 1" & (if Registry /= "" then " --registry " & Sh_Quote (Registry) else "") & (if Quiet_Pending then " --quiet-pages" else ""));
      return To_String (Cmd);
   end Child_Command;

   --  Run a stage for the book, or for each volume of a set in turn (--volume ID-or-SLUG for one); all of them
   --  are run even when one fails, and the result is Ok only when every one is.  With --jobs N (default 4) the
   --  volumes are built N at a time, each by a run of this program of its own (the volumes are independent
   --  of each other given the page maps, which every run reads).
   procedure For_Each (Proc : Stage_Proc; Stage_Name : String; C_In : Run_Config; Ok : out Boolean) is
      C : Run_Config := C_In;
      One : constant String := Outline.Canonical_Id (Argument_Value ("volume", ""));
      Found : Boolean := False;
      Chosen : Natural := 0;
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
            Chosen := Chosen + 1;
         end if;
      end loop;
      if Chosen = 0 then
         raise Usage_Error with "--volume " & One & ": no such volume";
      end if;
      --  the stages that render text read the pre-scan of the set; it is made once, here, and every volume's run
      --  (in this process or its own) reads it
      if Length (C.Registry) = 0 and then Stage_Name in "typst" | "html" | "markdown" then
         declare
            Errs, Warns : Materialize.Error_List;
            Reg : constant String := To_String (C.Base_Out) & "/set.registry";
         begin
            begin
               Build.Make_Registry (Request_Of (C, "", "book.typ", Stage_Name = "markdown"), Reg, Errs, Warns);
            exception
               when E : others =>
                  Err (Ada.Exceptions.Exception_Message (E));
                  Ok := False;
                  return;
            end;
            Print_Problems (Errs, Warns);
            if Natural (Errs.Length) /= 0 then
               Err ("the set has errors in its index markers, notes or citations");
               Ok := False;
               return;
            end if;
            C.Registry := To_Unbounded_String (Reg);
         end;
      end if;
      if C.Jobs > 1 and then Chosen > 1 and then Stage_Name /= "" then
         declare
            use GNAT.OS_Lib;
            Running : Natural := 0;
            Pid, Done : Process_Id;
            Success : Boolean;
            type Pid_List is array (Positive range 1 .. 4096) of Process_Id;
            Pids : Pid_List := [others => Invalid_Pid];

            procedure Reap is
            begin
               Wait_Process (Done, Success);
               if Done = Invalid_Pid then
                  Running := 0;
                  return;
               end if;
               Running := Running - 1;
               Ok := Ok and then Success;
            end Reap;
         begin
            Put_Line ("building " & Natural'Image (Chosen) & " volumes," & Positive'Image (C.Jobs) & " at a time");
            for V of C.Vols loop
               if One = "" or else One = To_String (V.Uuid) or else One = To_String (V.Slug) then
                  while Running >= C.Jobs loop
                     Reap;
                  end loop;
                  Pid := Non_Blocking_Spawn
                    ("/bin/sh", Argument_List'(1 => new String'("-c"),
                                               2 => new String'(Child_Command (Stage_Name, To_String (V.Uuid), To_String (C.Registry)))));
                  if Pid = Invalid_Pid then
                     Ok := False;
                  else
                     Running := Running + 1;
                  end if;
               end if;
            end loop;
            while Running > 0 loop
               Reap;
            end loop;
            pragma Unreferenced (Pids);
         end;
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
   --  the page maps of every volume, one after the other (to see whether a pass moved a page)
   function Page_Maps_Of (C : Run_Config) return String is
      B : Unbounded_String;
   begin
      for V of C.Vols loop
         declare
            Path : constant String := To_String (C.Base_Out) & "/" & To_String (V.Slug) & ".pages.csv";
         begin
            if Ada.Directories.Exists (Path) then
               Append (B, Files.Read (Path));
            end if;
            Append (B, "|");
         end;
      end loop;
      return To_String (B);
   end Page_Maps_Of;

   --  how many references of the volumes depend on page maps (each typst stage leaves its count in a file)
   function Foreign_Total (C : Run_Config) return Natural is
      N : Natural := 0;
   begin
      for V of C.Vols loop
         declare
            Path : constant String := To_String (C.Base_Out) & "/" & To_String (V.Slug) & ".foreign";
         begin
            if Ada.Directories.Exists (Path) then
               N := N + Natural'Value (Files.Read (Path));
            end if;
         exception
            when Constraint_Error => null;
         end;
      end loop;
      return N;
   end Foreign_Total;

   procedure Build_Set (C : Run_Config; Ok : out Boolean) is
      Max_Passes : constant := 5;
      Pass : Natural := 0;
      Cover_Ok : Boolean;
      Before : Unbounded_String;
   begin
      Ok := True;
      loop
         Pass := Pass + 1;
         Pages_Changed := False;
         Tokens.Reset_Foreign_Page_Refs;
         Quiet_Pending := Pass < Max_Passes;
         Before := To_Unbounded_String (Page_Maps_Of (C));
         declare
            Typst_Ok, Pdf_Ok : Boolean;
         begin
            For_Each (Run_Typst'Access, "typst", C, Typst_Ok);
            if not Typst_Ok then
               Ok := False;
               return;
            end if;
            For_Each (Run_Pdf'Access, "pdf", C, Pdf_Ok);
            if not Pdf_Ok then
               Ok := False;
               return;
            end if;
         end;
         Pages_Changed := Page_Maps_Of (C) /= To_String (Before);
         exit when Foreign_Total (C) = 0 or else not Pages_Changed;
         if Pass >= Max_Passes then
            Err ("the page numbers of the volumes did not settle after" & Natural'Image (Max_Passes)
                 & " passes (a page reference to another volume moves the page it is on)");
            Ok := False;
            return;
         end if;
         Msg ("page maps changed: building the volumes again (pass" & Natural'Image (Pass + 1) & ")");
      end loop;
      Quiet_Pending := False;
      For_Each (Run_Cover'Access, "", C, Cover_Ok);
      --  a skipped cover is not a failure, a cover that failed to compile is
      Ok := Cover_Ok or else Cover_Skipped;
   end Build_Set;

   Sub    : Stage;
   Ok     : Boolean := True;

   procedure Main_Body is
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
      --  lint before building: an outline and a heading that give one entry two titles stop the build
      if Sub in S_All | S_Typst | S_Pdf | S_Html | S_Full | S_Markdown | S_Check then
         declare
            Clean : Boolean;
         begin
            Titles.Lint (Request_Of (C, "", "book.typ", False), Clean);
            if not Clean and then not Has_Flag ("force") then
               Err ("lint failed, nothing built: `buildabook titles` makes them agree, --force builds with the headings'");
               Ada.Command_Line.Set_Exit_Status (Exit_Error);
               return;
            end if;
         end;
      end if;
      case Sub is
         when S_Typst =>
            For_Each (Run_Typst'Access, "typst", C, Ok);
            if Ok and then C.Is_Set and then Argument_Value ("volume", "") = "" then
               begin
                  Build.Write_Number_Map_Titled (Request_Of (C, "", "book.typ", False), To_String (C.Number_Map));
               exception
                  when E : others =>
                     Err (Ada.Exceptions.Exception_Message (E));
                     Ok := False;
               end;
            end if;
         when S_Pdf =>
            For_Each (Run_Pdf'Access, "pdf", C, Ok);
         when S_Html =>
            For_Each (Run_Html'Access, "html", C, Ok);
            if Ok and then C.Is_Set and then C.Cfg_All.Set_Present and then Argument_Value ("volume", "") = "" then
               Run_Set (C, True, Ok);
            end if;
         when S_Cover =>
            For_Each (Run_Cover'Access, "", C, Ok);
         when S_Full =>
            For_Each (Run_Full'Access, "", C, Ok);
         when S_Check =>
            Run_Check (C, Ok);
         when S_Number_Map =>
            Run_Number_Map (C, Ok);
         when S_Titles =>
            Titles.Reconcile (Request_Of (C, "", "book.typ", False), Has_Flag ("dry-run"), Ok);
         when S_Uuid =>
            Run_Uuid (C, Ok);
         when S_Rename =>
            Run_Rename (C, Ok);
         when S_Readme =>
            For_Each (Run_Readme'Access, "", C, Ok);
         when S_Set =>
            if Has_Flag ("print-set-template") then
               Put_Line (Set_Templates.Pdf_Template (1 .. Set_Templates.Pdf_Template'Length - 1));
            elsif Has_Flag ("print-set-html-template") then
               Put_Line (Set_Templates.Html_Template (1 .. Set_Templates.Html_Template'Length - 1));
            else
               Run_Set (C, False, Ok);
               if Ok and then Has_Flag ("with-html") then
                  Run_Set (C, True, Ok);
               end if;
            end if;
         when S_Markdown =>
            For_Each (Run_Markdown'Access, "markdown", C, Ok);
         when S_All =>
            --  default: build what it can, in order, each stage guarded by the
            --  previous stage's output so a failure never cascades.
            if C.Is_Set then
               Build_Set (C, Ok);
               if Ok and then C.Cfg_All.Set_Present then
                  Run_Set (C, False, Ok);
               end if;
               if Ok then
                  begin
                     Build.Write_Number_Map_Titled (Request_Of (C, "", "book.typ", False), To_String (C.Number_Map));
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
                        if Cover_Ok and then Has_Flag ("with-full") then
                           Run_Full (C, Ok);
                        end if;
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
   end Main_Body;

begin
   Main_Body;
end Buildabook_Cli;
