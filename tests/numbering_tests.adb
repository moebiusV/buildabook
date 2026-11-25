--  numbering_tests.adb — the numbering engine: row kinds, numbers, display
--  strings, directive regimes, and the duplicate-UUID error.

with AUnit; use AUnit;
with AUnit.Assertions; use AUnit.Assertions;
with AUnit.Test_Cases; use AUnit.Test_Cases;
with Ada.Strings.Unbounded;

with Files;
with Outline;

package body Numbering_Tests is

   use Ada.Strings.Unbounded;
   use type Outline.Kind;
   use type Outline.Number_Style;

   type Test is new Test_Case with null record;

   overriding function Name (T : Test) return Message_String;
   overriding procedure Register_Tests (T : in out Test);

   Outline_Path : constant String := "/tmp/bba-test-outline.txt";

   function Load_Outline (Text : String) return Outline.Outline_Type is
   begin
      Files.Write (Outline_Path, Text);
      return Outline.Load (Outline_Path);
   end Load_Outline;

   procedure Test_Basic (T : in out Test_Case'Class) is
      pragma Unreferenced (T);
      O : Outline.Outline_Type := Load_Outline
        ("p:id00100  Part One" & ASCII.LF &
         "c:id00001  First Chapter" & ASCII.LF &
         "c:id00002  Second Chapter" & ASCII.LF &
         "c:label:Appendix|App" & ASCII.LF & "c:number:letter" & ASCII.LF & "c:count:1" & ASCII.LF & "c:id09001  Appendix A" & ASCII.LF);
   begin
      Assert (Natural (O.Rows.Length) = 4, "expected 4 outline rows");

      Assert (O.Rows (1).K = Outline.Part, "row 1 is a part");
      Assert (O.Rows (1).N = 1, "part numbered 1");
      Assert (Outline.Display (O.Rows (1)) = "Part I",
              "part renders as 'Part I' (roman)");

      Assert (O.Rows (2).K = Outline.Chapter, "row 2 is a chapter");
      Assert (O.Rows (2).N = 1, "first chapter numbered 1");
      Assert (Outline.Display (O.Rows (2)) = "Chapter 1",
              "chapter renders as 'Chapter 1'");

      Assert (O.Rows (3).N = 2, "second chapter numbered 2");
      Assert (Outline.Display (O.Rows (3)) = "Chapter 2",
              "second chapter renders as 'Chapter 2'");

      Assert (O.Rows (4).K = Outline.Chapter, "row 4 is a chapter written as an appendix");
      Assert (Outline.Display (O.Rows (4)) = "Appendix A",
              "appendix renders as 'Appendix A' (letter)");
   end Test_Basic;

   procedure Test_Sections (T : in out Test_Case'Class) is
      pragma Unreferenced (T);
      O : Outline.Outline_Type := Load_Outline
        ("c:id00001  First Chapter" & ASCII.LF &
         "s:id00300  ""First Section""" & ASCII.LF &
         "s:id00301  ""Second Section""" & ASCII.LF);
   begin
      Assert (Natural (O.Rows.Length) = 3, "expected 3 outline rows");
      Assert (O.Rows (2).K = Outline.Section, "row 2 is a section");
      Assert (O.Rows (2).N = 1, "first section numbered 1");
      Assert (O.Rows (3).N = 2, "second section numbered 2");
      Assert (Outline.Display (O.Rows (2)) = "§1",
              "section renders as the section sign + number");
   end Test_Sections;

   procedure Test_Label_Directive (T : in out Test_Case'Class) is
      pragma Unreferenced (T);
      O : Outline.Outline_Type := Load_Outline
        ("c:label:Warrant|Wt" & ASCII.LF &
         "c:id00001  First" & ASCII.LF &
         "c:number:roman" & ASCII.LF &
         "c:id00002  Second" & ASCII.LF);
   begin
      Assert (O.Rows (1).Label = "Warrant", "label directive sets the label");
      Assert (O.Rows (1).Short = "Wt", "label directive sets the short form");
      Assert (Outline.Display (O.Rows (1)) = "Warrant 1",
              "custom label renders as 'Warrant 1'");
      Assert (Outline.Display (O.Rows (1), Short_Form => True) = "Wt 1",
              "short form renders as 'Wt 1'");

      Assert (O.Rows (2).Style = Outline.Roman,
              "number directive sets the style");
      Assert (Outline.Display (O.Rows (2)) = "Warrant II",
              "roman style renders as 'Warrant II'");
   end Test_Label_Directive;

   procedure Test_Duplicate_Uuid (T : in out Test_Case'Class) is
      pragma Unreferenced (T);
      Raised : Boolean := False;
   begin
      Files.Write (Outline_Path,
        "c:id00001  First" & ASCII.LF &
        "c:id00001  Dup" & ASCII.LF);
      begin
         declare
            O : Outline.Outline_Type := Outline.Load (Outline_Path);
         begin
            pragma Unreferenced (O);
            null;
         end;
      exception
         when Outline.Outline_Error =>
            Raised := True;
      end;
      Assert (Raised, "duplicate UUID should raise Outline_Error");
   end Test_Duplicate_Uuid;

   procedure Test_Front_Matter (T : in out Test_Case'Class) is
      pragma Unreferenced (T);
      O : Outline.Outline_Type := Load_Outline
        ("n:id02010  Compiler's Preface" & ASCII.LF &
         "u:id09000  Unlisted Note" & ASCII.LF &
         "d:id03000  Prologue" & ASCII.LF &
         "c:id00001  First Chapter" & ASCII.LF);
   begin
      Assert (Natural (O.Rows.Length) = 4, "expected 4 outline rows");

      Assert (O.Rows (1).K = Outline.Front_Matter, "n: is front matter");
      Assert (O.Rows (1).Toc, "front matter is TOC-listed");
      Assert (O.Rows (1).Style = Outline.No_Number,
              "front matter is unnumbered");
      Assert (Outline.Display (O.Rows (1)) = "Compiler's Preface",
              "front matter renders as its title");

      Assert (O.Rows (2).K = Outline.Unlisted, "u: is unlisted");
      Assert (not O.Rows (2).Toc, "unlisted is omitted from the TOC");
      Assert (Outline.Display (O.Rows (2)) = "Unlisted Note",
              "unlisted renders as its title");

      Assert (O.Rows (3).K = Outline.Division, "d: is a division");
      Assert (O.Rows (3).Toc, "division is TOC-listed");
   end Test_Front_Matter;

   procedure Test_Prefix (T : in out Test_Case'Class) is
      pragma Unreferenced (T);
      O : constant Outline.Outline_Type := Load_Outline
        ("c:id00001  C" & ASCII.LF &
         "s:id00010  Default" & ASCII.LF &
         "s:prefix:Section" & ASCII.LF &
         "s:id00011  Word" & ASCII.LF &
         "s+" & ASCII.LF &
         "s:id00012  Word deeper" & ASCII.LF &
         "s:prefix:" & ASCII.LF &
         "s:id00013  Bare" & ASCII.LF &
         "s:default:prefix" & ASCII.LF &
         "s:id00014  Back" & ASCII.LF);
   begin
      Assert (Outline.Display (O.Rows (2)) = "§1", "default sign");
      Assert (Outline.Display (O.Rows (3)) = "Section 2", "a word as the prefix gets a blank");
      Assert (Outline.Display (O.Rows (4)) = "Section 2.1", "the prefix holds at every depth");
      Assert (Outline.Display (O.Rows (5)) = "2.2", "an empty prefix gives the bare path");
      Assert (Outline.Display (O.Rows (5), Path_Only => True) = "2.2", "|p is the path");
      Assert (Outline.Display (O.Rows (6)) = "§2.3", "default:prefix puts the sign back");
   end Test_Prefix;

   procedure Test_Units_As_Parents (T : in out Test_Case'Class) is
      pragma Unreferenced (T);
      O : constant Outline.Outline_Type := Load_Outline
        ("c:id00001  C" & ASCII.LF &
         "s:id00010  Sec" & ASCII.LF &
         "c:label:Appendix|App" & ASCII.LF & "c:number:letter" & ASCII.LF & "c:count:1" & ASCII.LF & "c:id00020  App" & ASCII.LF &
         "s:root:chapter" & ASCII.LF &
         "s:id00021  In app" & ASCII.LF &
         "s+" & ASCII.LF &
         "s:id00022  Deeper" & ASCII.LF &
         "p:id00030  Part" & ASCII.LF &
         "s:id00031  In part" & ASCII.LF);
   begin
      Assert (Outline.Display (O.Rows (2)) = "§1", "chapter section");
      Assert (Outline.Display (O.Rows (4)) = "§A.1", "an appendix is a parent: the path begins with its letter");
      Assert (Outline.Display (O.Rows (5)) = "§A.1.1", "and deeper");
      Assert (To_String (O.Rows (4).Parent) = "id00020", "the parent of the section is the appendix");
      Assert (Outline.Display (O.Rows (7)) = "§I.1", "a part is a parent too");
   end Test_Units_As_Parents;

   procedure Test_Figures_Volumes (T : in out Test_Case'Class) is
      pragma Unreferenced (T);
      O : constant Outline.Outline_Type := Load_Outline
        ("v:id00900  V1" & ASCII.LF &
         "c:id00001  C" & ASCII.LF &
         "f:id00040  F" & ASCII.LF &
         "f:id00041  G" & ASCII.LF &
         "c:id00002  D" & ASCII.LF &
         "f:id00042  H" & ASCII.LF &
         "v:id00910  V2" & ASCII.LF &
         "c:id00003  E" & ASCII.LF);
   begin
      Assert (O.Has_Volumes, "volumes");
      Assert (Outline.Display (O.Rows (1)) = "Volume 1", "volume");
      Assert (Outline.Display (O.Rows (3)) = "Figure 1.1", "figure per chapter");
      Assert (Outline.Display (O.Rows (3), Number_Only => True) = "1.1", "figure number");
      Assert (Outline.Display (O.Rows (4)) = "Figure 1.2", "second figure");
      Assert (Outline.Display (O.Rows (6)) = "Figure 2.1", "restart at the next chapter");
      Assert (Outline.Display (O.Rows (8)) = "Chapter 1", "chapters restart in the next volume");
      Assert (To_String (O.Rows (8).Volume) = "id00910", "the volume of an entry");
   end Test_Figures_Volumes;

   function Name (T : Test) return Message_String is
      pragma Unreferenced (T);
   begin
      return Format ("Numbering engine");
   end Name;

   procedure Register_Tests (T : in out Test) is
   begin
      Registration.Register_Routine (T, Test_Basic'Access, "basic numbering");
      Registration.Register_Routine (T, Test_Sections'Access, "sections");
      Registration.Register_Routine (T, Test_Label_Directive'Access, "label + number directives");
      Registration.Register_Routine (T, Test_Duplicate_Uuid'Access, "duplicate UUID");
      Registration.Register_Routine (T, Test_Front_Matter'Access, "front matter + unlisted");
      Registration.Register_Routine (T, Test_Prefix'Access, "section prefix");
      Registration.Register_Routine (T, Test_Units_As_Parents'Access, "appendix and part as parents of sections");
      Registration.Register_Routine (T, Test_Figures_Volumes'Access, "figures and volumes");
   end Register_Tests;

   function Suite return Access_Test_Suite is
      Ret : constant Access_Test_Suite := new Test_Suite;
   begin
      Ret.Add_Test (Test_Case_Access'(new Test));
      return Ret;
   end Suite;

end Numbering_Tests;
