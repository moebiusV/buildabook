--  build.ads — the render orchestration: outline → file map → materialize →
--  number_map + book.typ, in one pass, plus the check and number-map helpers.

with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Materialize;
with Outline;

package Build is

   use Ada.Strings.Unbounded;

   Build_Error : exception;

   --  One volume of a set: its uuid in the outline, where its chapter sources are, and the slug that names its
   --  files (<slug>.pdf, <slug>.pages.csv ...).
   type Volume_Source is record
      Uuid    : Unbounded_String;
      Src_Dir : Unbounded_String;
      Slug    : Unbounded_String;
      Title   : Unbounded_String;           -- the title of the volume (its v: row)
      Label   : Unbounded_String;           -- how the volume is written: "Volume 2"
   end record;
   package Volume_Vectors is new Ada.Containers.Vectors (Positive, Volume_Source);

   --  What one render of a book, or of one volume of a set, needs.
   type Request is record
      Outline_Path  : Unbounded_String;
      Src_Dir       : Unbounded_String;     -- the sources of a book without volumes
      Filemap_Path  : Unbounded_String;     -- "" = none
      Template_Path : Unbounded_String;     -- "" for a plain Markdown copy
      Out_Dir       : Unbounded_String;     -- where the Markdown files and book.typ are written
      Number_Map    : Unbounded_String;     -- "" = write none
      Book_Name     : Unbounded_String := To_Unbounded_String ("book.typ");
      Volume        : Unbounded_String;     -- the uuid of the volume to write; "" for a book without volumes
      Volumes       : Volume_Vectors.Vector;   -- every volume of the set (sources and slugs), when the outline has volumes
      Pages_Dir     : Unbounded_String;     -- where the <slug>.pages.csv page maps of the volumes are
      Opts          : Materialize.Options;
      Notes_Per_Volume : Boolean := False;   -- footnotes numbered per volume (default: per chapter)
      Cite_Numbered    : Boolean := False;   -- citations as [3] (default: author-year)
      Cf_Label         : Unbounded_String;   -- the build block's cf: the lead word of a |cf reference ("" = the default)
      Page_Word        : Unbounded_String;   -- the build block's page-word ("" = the default)
      Xref_Pages       : Boolean := False;   -- the build block's xref-pages: every plain reference carries its page
      Half_Title    : Unbounded_String;     -- raw Typst of the half-title of this volume ("" = none)
      Registry_Path : Unbounded_String;     -- a registry file written by Make_Registry: the pre-scan of the set, read instead of repeated
   end record;

   --  Render one book, or one volume of a set.  Fatal problems raise Build_Error; unresolvable tokens go to
   --  Errors, warnings to Warnings, and the rendering goes on.
   procedure Render_Book
     (Q        : Request;
      Errors   : in out Materialize.Error_List;
      Warnings : in out Materialize.Error_List);

   --  Pre-scan the whole set once (the anchors, index markers, notes, citations and bibliography of every volume)
   --  and write what it found to Path, so that the runs of the volumes (each its own process, or one after the
   --  other) read it instead of scanning every volume again.  Problems found go to Errors and Warnings.
   procedure Make_Registry
     (Q : Request; Path : String;
      Errors : in out Materialize.Error_List; Warnings : in out Materialize.Error_List);

   --  The volumes (uuid, title, label as written) a registry file lists, so that a run given a registry does not
   --  parse the outline just to find the volumes.
   function Registry_Volumes (Path : String) return Volume_Vectors.Vector;

   --  The page map of a volume from `typst query` output (a JSON array of [id, page] pairs) as id,page lines.
   function Page_Map_Csv (Query_Output : String) return String;

   --  Run the full render.  Book_Name is the file written in Out_Dir; the HTML
   --  stage passes "book-html.typ" so the paged book.typ is left alone.  Fatal problems (missing outline or template)
   --  raise Build_Error; per-file problems (unresolvable tokens, unmatched
   --  headings) are returned in the error list so the caller can report and
   --  keep going.
   function Render
     (Outline_Path  : String;
      Src_Dir       : String;
      Filemap_Path  : String;   -- "" = none
      Template_Path : String;
      Out_Dir       : String;
      Number_Map    : String;
      Book_Name     : String := "book.typ") return Materialize.Error_List;

   --  Write number_map.csv only: parse and number the outline, emit the audit,
   --  and do nothing else.  Raises Build_Error when the outline is missing.
   procedure Write_Number_Map_Only (Outline_Path : String; Number_Map : String);

   --  The outline of Q with the titles of the chapter and section headings in place of its own.  The title of an
   --  entry is what follows its [[c:id]] or [[s:id]] token in a heading of its file (or precedes it); an entry with no
   --  file, no such heading or nothing beside the token keeps the title of the outline.
   function Titled_Outline (Q : Request) return Outline.Outline_Type;

   --  The heading that holds an entry's own token: in the file Path, on Line; Title is what it gives the entry ("" when
   --  nothing stands beside the token).  Index is the entry's row in the outline.
   type Heading_Place is record
      Index : Positive;
      Path  : Unbounded_String;
      Line  : Positive;
      Title : Unbounded_String;
      Level : Natural := 0;    -- the number of # of that heading
      Digit : Natural := 0;    -- the depth written on its token (sec3:), 0 when none
   end record;
   package Place_Vectors is new Ada.Containers.Vectors (Positive, Heading_Place);

   --  The outline of Q with its own titles, and for every entry that has a heading, that heading (one an entry: the
   --  first that gives a title, else the first).
   procedure Find_Headings (Q : Request; O : out Outline.Outline_Type; Places : out Place_Vectors.Vector);

   --  number_map.csv for the whole outline, with the titles of the headings.
   procedure Write_Number_Map_Titled (Q : Request; Number_Map : String);

   --  The summary of a `check` run.
   type Check_Result is record
      Matched   : Natural;   -- outline entries matched to a file
      Missing   : Natural;   -- non-section/stack/part entries without a file
      Unmatched : Natural;   -- .md files in Src_Dir not referenced by the map
      Rows      : Natural;   -- total outline rows
   end record;

   --  Validate outline + filemap + tokens without emitting anything.  Fatal
   --  problems (missing outline/source, parse errors, file-map errors) raise
   --  Build_Error.  Unresolvable tokens and (without a filemap) unmatched files
   --  are appended to Errors; non-fatal warnings (missing entries, unmatched
   --  files under a filemap) are appended to Warnings.
   function Check
     (Outline_Path : String;
      Src_Dir      : String;
      Filemap_Path : String;
      Errors       : in out Materialize.Error_List;
      Warnings     : in out Materialize.Error_List) return Check_Result;

   --  The same for a whole set of volumes (every volume is checked) and with the options.
   function Check_Book
     (Q        : Request;
      Errors   : in out Materialize.Error_List;
      Warnings : in out Materialize.Error_List) return Check_Result;

   --  Write number_map.csv for the whole outline, or the entries of one volume.
   procedure Write_Number_Map_Volume (Outline_Path : String; Number_Map : String; Volume : String);

   --  The number map of the whole outline and of each volume (Volumes_Paths: uuid, path pairs), from one parse.
   package Path_Vectors is new Ada.Containers.Vectors (Positive, Unbounded_String);
   procedure Write_Number_Maps
     (Q : Request; Whole : String; Paths : Path_Vectors.Vector);

   --  The documents of a book, or of one volume of a set (Volume is its uuid; "" = all): the files of the filemap
   --  that the outline gives a place to, in outline order, once each, with the first entry that names the file (a
   --  chapter, an appendix, a division ...).  This is the list that render and check walk, so a listing made from it
   --  (the readme) has the same documents in the same order with the same numbers as the book.  A book with no
   --  filemap takes its files from the headings, as the build does.
   type Document is record
      File : Unbounded_String;     -- the file name, as the filemap gives it
      Row  : Outline.Row;
   end record;
   package Document_Vectors is new Ada.Containers.Vectors (Positive, Document);

   function Documents
     (Outline_Path : String; Src_Dir : String; Filemap_Path : String; Volume : String := "")
      return Document_Vectors.Vector;

   --  The outline, parsed (for the CLI, which needs the volumes).
   function Parse_Outline (Outline_Path : String) return Outline.Outline_Type;

   --  The next free idNNNNN: the highest UUID already in use (scanned from the
   --  outline and every .md source file) plus one, zero-padded to five digits.
   --  Used by `buildabook uuid` so a writer (human or LLM) can mint a fresh
   --  UUID for a new chapter, section, or anchor without colliding.
   function Next_Uuid (Outline_Path : String; Src_Dir : String) return String;

end Build;
