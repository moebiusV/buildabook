--  config.ads — the per-book configuration (book.conf), parsed by the parser
--  hbnf generated from grammars/book_conf.hbnf (obconf style).  It supplies the metadata
--  (title, author, slug) and the build/cover paths that the CLI falls back to
--  when no command-line flag overrides them.
--
--  book.conf is obconf syntax: bareword or "quoted" directives, `{ }` blocks,
--  `#` comments, `;`- or newline-terminated entries.  Example:
--
--      title "Telegraph to Turbo Jet"
--      author "David Walther"
--      slug   speedrun-telegraph-to-turbo-jet
--
--      build {
--          outline    outline.txt
--          src        chapters
--          out        rendered
--          template   book.header.typ
--          html-template book.html.typ    (optional, for `buildabook html`)
--          number-map number_map.csv
--      }
--
--      cover {
--          source cover.typ
--          output speedrun-cover.pdf
--      }

with Ada.Containers.Vectors;
with Spine;
with Ada.Strings.Unbounded;

package Config is

   use Ada.Strings.Unbounded;

   Config_Error : exception;

   --  One volume of a set (the volumes block of book.conf, one block per volume uuid):
   --
   --      volumes {
   --          id00900 { slug pdp64-manual  src manual/chapters  template manual/template.typ }
   --          id00901 { slug pdp64-annex   src annex/chapters   template annex/template.typ }
   --      }
   type Volume_Config is record
      Uuid          : Unbounded_String;
      Slug          : Unbounded_String;
      Src           : Unbounded_String;
      Template      : Unbounded_String;
      Html_Template : Unbounded_String;
      Cover_Src     : Unbounded_String;
      Cover_Out     : Unbounded_String;
      Description   : Unbounded_String;
      Readme        : Unbounded_String;
   end record;
   package Volume_Vectors is new Ada.Containers.Vectors (Positive, Volume_Config);

   type Book_Config is record
      Title      : Unbounded_String;
      Subtitle   : Unbounded_String;
      Tagline    : Unbounded_String;
      Author     : Unbounded_String;
      Year       : Unbounded_String;
      Publisher  : Unbounded_String;
      City       : Unbounded_String;
      Isbn       : Unbounded_String;
      Slug       : Unbounded_String;

      --  the build block
      Outline    : Unbounded_String;
      Src        : Unbounded_String;
      Out_Dir    : Unbounded_String;
      Template   : Unbounded_String;
      Html_Template : Unbounded_String;   --  optional: the template for `buildabook html`
      Number_Map : Unbounded_String;
      Literal_Code : Unbounded_String;   --  "yes": [[ ]] in code fences and code spans is left as it is
      Markdown_Out : Unbounded_String;   --  the directory of the plain Markdown copy (`buildabook markdown`)
      Cf_Label   : Unbounded_String;     --  the lead word of a [[...|cf]] reference (default "cf.")
      Page_Word  : Unbounded_String;     --  the word before a page number (default "page")
      Xref_Pages : Unbounded_String;     --  "yes": every plain reference carries its page

      Volumes    : Volume_Vectors.Vector;

      --  the set block: the title page of a set of volumes, and the settings of the notes and citations
      Set_Present   : Boolean := False;
      Set_Title     : Unbounded_String;
      Set_Subtitle  : Unbounded_String;
      Set_Author    : Unbounded_String;
      Set_Year      : Unbounded_String;
      Set_Contents  : Unbounded_String;   --  "volumes" (default) or "chapters"
      Set_Half_Title : Unbounded_String;  --  "yes": each volume starts with a half-title
      Set_Template  : Unbounded_String;
      Set_Html_Template : Unbounded_String;
      Set_Slug      : Unbounded_String;
      Notes_Numbering : Unbounded_String; --  "chapter" (default) or "volume"
      Cite_Style    : Unbounded_String;   --  "author-year" (default) or "numbered"

      --  the cover block
      Cover_Src  : Unbounded_String;
      Cover_Out  : Unbounded_String;
      Cover_Printer : Unbounded_String;   --  the older place of the print block's printer and paper
      Cover_Paper   : Unbounded_String;

      --  the print block (spine.ads); Print_Present: there is one
      Print         : Spine.Print_Spec;
      Print_Present : Boolean := False;

      Watermark     : Unbounded_String;   --  the Typst inside watermark { }; "" = none
   end record;

   --  Load book.conf.  Path = "" or a missing file returns an all-empty
   --  config (every field "" = "unset", so the caller falls back to its
   --  built-in defaults).  A malformed file raises Config_Error.
   function Load (Path : String) return Book_Config;

end Config;
