--  materialize_tests.adb — the materialize pass: tables passing whole
--  and per-file token resolution errors.

with AUnit; use AUnit;
with AUnit.Assertions; use AUnit.Assertions;
with AUnit.Test_Cases; use AUnit.Test_Cases;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with Files;
with Materialize;
with Outline;
with Tokens;

package body Materialize_Tests is

   use Ada.Strings.Unbounded;

   type Test is new Test_Case with null record;

   overriding function Name (T : Test) return Message_String;
   overriding procedure Register_Tests (T : in out Test);

   --  Build a markdown table with Rows data rows.
   function Table (Rows : Natural) return String is
      B : Unbounded_String;
   begin
      Append (B, "| Col1 | Col2 |");
      Append (B, ASCII.LF);
      Append (B, "|---|---|");
      Append (B, ASCII.LF);
      for I in 1 .. Rows loop
         Append (B, "| r" & Ada.Strings.Fixed.Trim (Natural'Image (I), Ada.Strings.Left)
                   & " | c" & Ada.Strings.Fixed.Trim (Natural'Image (I), Ada.Strings.Left) & " |");
         Append (B, ASCII.LF);
      end loop;
      return To_String (B);
   end Table;

   --  a table is never cut: the PDF breaks it at the page, the Markdown is just a table
   procedure Test_Table_Split (T : in out Test_Case'Class) is
      pragma Unreferenced (T);
      Outline_Path : constant String := "/tmp/bba-test-tab-outline.txt";
      Src_Path     : constant String := "/tmp/bba-test-tab.md";
      Dst_Path     : constant String := "/tmp/bba-test-tab-out.md";
      Whole        : constant String := Table (500);
      R            : Tokens.Resolver;
      Errors       : Materialize.Error_List;
   begin
      Files.Write (Outline_Path, "c:id00001  C" & ASCII.LF);
      R.O := Outline.Load (Outline_Path);
      Files.Write (Src_Path, Whole);
      Materialize.Materialize_File (R, Src_Path, Dst_Path, Errors);
      Assert (Files.Read (Dst_Path) = Whole, "a 500-row table passes through untouched");
      Assert (Ada.Strings.Fixed.Count (Files.Read (Dst_Path), "| Col1 | Col2 |") = 1,
              "one header, no split");
   end Test_Table_Split;

   procedure Test_Scan (T : in out Test_Case'Class) is
      pragma Unreferenced (T);

      --  the text after the scanner, with each token written as <body>
      function Flat (Text : String; Literal : Boolean) return String is
         B : Unbounded_String;
      begin
         for S of Materialize.Scan (Text, Literal) loop
            if S.Is_Token then
               Append (B, "<" & To_String (S.Text) & ">");
            else
               Append (B, S.Text);
            end if;
         end loop;
         return To_String (B);
      end Flat;
      BT : constant Character := '`';
   begin
      Assert (Flat ("a [[c:id1]] b", False) = "a <c:id1> b", "a token");
      Assert (Flat ("a \[[c:id1]] b", False) = "a [[c:id1]] b", "an escaped brace pair is text");
      Assert (Flat ("a \\[[c:id1]] b", False) = "a \<c:id1> b", "two backslashes: one backslash, then a token");
      Assert (Flat ("a \\\[[c:x]] b", False) = "a \[[c:x]] b", "three: one backslash, then text");
      Assert (Flat ("a \n b", False) = "a \n b", "a backslash elsewhere is untouched");
      Assert (Flat ("[[c:x", False) = "[[c:x", "an unclosed brace pair is text");
      Assert (Flat (BT & "[[c:x]]" & BT & " [[c:y]]", False) = BT & "<c:x>" & BT & " <c:y>", "code resolves by default");
      Assert (Flat (BT & "[[c:x]]" & BT & " [[c:y]]", True) = BT & "[[c:x]]" & BT & " <c:y>", "an inline span is literal when asked");
      Assert (Flat ("```" & ASCII.LF & "[[c:x]]" & ASCII.LF & "```" & ASCII.LF & "[[c:y]]", True)
              = "```" & ASCII.LF & "[[c:x]]" & ASCII.LF & "```" & ASCII.LF & "<c:y>", "a fence is literal when asked");
      Assert (Flat (BT & BT & "a ` [[c:x]]" & BT & BT & " [[c:y]]", True)
              = BT & BT & "a ` [[c:x]]" & BT & BT & " <c:y>", "a double-backtick span holds a single one");
   end Test_Scan;

   procedure Test_Check_File (T : in out Test_Case'Class) is
      pragma Unreferenced (T);
      Outline_Path : constant String := "/tmp/bba-test-mcheck-outline.txt";
      Src_Path     : constant String := "/tmp/bba-test-mcheck.md";
      R            : Tokens.Resolver;
      Errors       : Materialize.Error_List;
   begin
      Files.Write (Outline_Path, "c:id00001  First Chapter" & ASCII.LF);
      R.O := Outline.Load (Outline_Path);

      Files.Write (Src_Path,
        "# [[c:id00001]] — Title" & ASCII.LF &
        ASCII.LF &
        "See [[c:id09999]]." & ASCII.LF);

      Materialize.Check_File (R, Src_Path, Errors);

      Assert (Natural (Errors.Length) = 1, "one unresolvable token is reported");
      if Natural (Errors.Length) = 1 then
         Assert (Ada.Strings.Fixed.Index (To_String (Errors (1)), "UUID not in outline") /= 0,
                 "the error names the missing UUID");
      end if;
   end Test_Check_File;

   function Name (T : Test) return Message_String is
      pragma Unreferenced (T);
   begin
      return Format ("Materialize pass");
   end Name;

   procedure Register_Tests (T : in out Test) is
   begin
      Registration.Register_Routine (T, Test_Table_Split'Access, "tables are not split");
      Registration.Register_Routine (T, Test_Check_File'Access, "resolution error reporting");
      Registration.Register_Routine (T, Test_Scan'Access, "scanner: escape, code");
   end Register_Tests;

   function Suite return Access_Test_Suite is
      Ret : constant Access_Test_Suite := new Test_Suite;
   begin
      Ret.Add_Test (Test_Case_Access'(new Test));
      return Ret;
   end Suite;

end Materialize_Tests;
