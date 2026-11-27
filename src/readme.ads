--  readme.ads — rebuild README.md from DESCRIPTION.md and the chapter .desc
--  sidecars.

package Readme is

   Readme_Error : exception;

   --  Write README.md.
   --
   --  Description_Path is the book header (DESCRIPTION.md): Title / Tagline /
   --  Creation-Date front matter followed by the intro prose.  Slug names the PDF
   --  in the Download table.  When Slug.html exists, the table gets an HTML row and
   --  the documents of the book link to their chapters in it (Slug.html#ch-NAME, NAME
   --  being the file name without ".md" and with anything but letters, digits, "_" and
   --  "-" turned into "-"); any other entry links to its Markdown source.
   --
   --  The contents come from the outline when Outline_Path exists: the documents the
   --  build walks (Build.Documents: the files of the filemap, in outline order; Volume
   --  is the uuid of one volume of a set, "" for all), each named as the book names it
   --  (Outline.Heading: "Chapter 1: ...", "Appendix A: ...", from the outline's own
   --  settings), so no number or label is written twice.  The .md.desc sidecar of a
   --  document gives what an outline cannot know: Tagline, Creation-Date, Last-Modified;
   --  its Title is only compared with the outline's (a difference is noted on standard
   --  error, and the outline wins).  A .md in Src_Dir with a sidecar that the outline
   --  does not place (a jacket copy) follows the documents, under its own Title.  With
   --  no outline, Src_Dir is scanned for sidecars, one entry each, sorted by file name,
   --  under the Title of the sidecar, and the book is the files named by Filemap
   --  ("" = every entry).  A document or file whose sidecar is missing is noted on
   --  standard error (an outline document is listed without a tagline and dates; any
   --  other file is skipped).
   procedure Write_Readme
     (Description_Path : String;
      Src_Dir          : String;
      Slug             : String;
      Out_Path         : String;
      Filemap          : String := "";
      Outline_Path     : String := "";
      Volume           : String := "");

end Readme;
