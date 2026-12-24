--  config.adb — parse book.conf into a Book_Config.  The parser is generated
--  by hbnf from grammars/book_conf.hbnf (Book_Conf_Grammar); the tree is
--  generic (a key, then a value or a { } block of keys), so the directives are
--  looked up by name here.

with Ada.Directories;
with Ada.Exceptions;

with Files;
with Outline;
with Book_Conf_Grammar;
with Book_Conf_Grammar.Parser;

package body Config is

   use Ada.Strings.Unbounded;
   use type Book_Conf_Grammar.Hyper_body_Access;
   use type Book_Conf_Grammar.Hyper_block_Access;
   use type Book_Conf_Grammar.Hyper_entry_Access;
   use type Book_Conf_Grammar.Hyper_mark_Access;

   --  A value's text.  A word is itself; a "quoted string" arrives with its
   --  quotes and backslash escapes, which are removed here (\x is x).
   function Text_Of (V : Book_Conf_Grammar.Hyper_value_Type) return String is
      S : constant String := To_String (V);
      B : Unbounded_String;
      I : Natural;
   begin
      if S'Length >= 2 and then S (S'First) = '"' and then S (S'Last) = '"' then
         I := S'First + 1;
         while I < S'Last loop
            if S (I) = '\' and then I + 1 < S'Last then
               I := I + 1;
            end if;
            Append (B, S (I));
            I := I + 1;
         end loop;
         return To_String (B);
      end if;
      return S;
   end Text_Of;

   --  The text of a directive's value, or "" if it has a block (or nothing).
   function Item_Text (It : Book_Conf_Grammar.Hyper_entry_Access) return String is
   begin
      if It.Hyper_body /= null and then It.Hyper_body.Hyper_block = null then
         return Text_Of (It.Hyper_body.Hyper_value);
      end if;
      return "";
   end Item_Text;

   --  The first value of the directive named Name in a block, or "".
   function Block_Text
     (B : Book_Conf_Grammar.Hyper_block_Type; Name : String) return String is
   begin
      for It of B.Hyper_block_1 loop
         if It.Hyper_entry /= null and then To_String (It.Hyper_entry.Hyper_key) = Name then
            return Item_Text (It.Hyper_entry);
         end if;
      end loop;
      return "";
   end Block_Text;

   --  The print block: every directive in it must be one we know, so that a misspelt one is not ignored.
   procedure Read_Print (C : in out Book_Config; B : Book_Conf_Grammar.Hyper_block_Type; Path : String) is
      P : Spine.Print_Spec renames C.Print;
   begin
      C.Print_Present := True;
      for It of B.Hyper_block_1 loop
         declare
            K : constant String :=
              (if It.Hyper_entry /= null then To_String (It.Hyper_entry.Hyper_key) else "watermark");
         begin
            if K not in "printer" | "binding" | "trim" | "paper" | "ink" | "finish" | "cover-stock"
                       | "bleed" | "wrap" | "spine" | "panel" | "flap"
            then
               raise Config_Error with Path & ": unknown directive '" & K & "' in the print block";
            end if;
         end;
      end loop;
      P.Printer := To_Unbounded_String (Block_Text (B, "printer"));
      P.Binding := To_Unbounded_String (Block_Text (B, "binding"));
      P.Trim    := To_Unbounded_String (Block_Text (B, "trim"));
      P.Paper   := To_Unbounded_String (Block_Text (B, "paper"));
      P.Ink     := To_Unbounded_String (Block_Text (B, "ink"));
      P.Finish  := To_Unbounded_String (Block_Text (B, "finish"));
      P.Stock   := To_Unbounded_String (Block_Text (B, "cover-stock"));
      P.Bleed   := To_Unbounded_String (Block_Text (B, "bleed"));
      P.Wrap    := To_Unbounded_String (Block_Text (B, "wrap"));
      P.Spine   := To_Unbounded_String (Block_Text (B, "spine"));
      P.Panel   := To_Unbounded_String (Block_Text (B, "panel"));
      P.Flap    := To_Unbounded_String (Block_Text (B, "flap"));
   end Read_Print;

   --  What is between the braces of watermark { }, "" when that is only white space.
   function Inside (Raw : String) return String is
      S : constant String := Raw (Raw'First + 1 .. Raw'Last - 1);
   begin
      for Ch of S loop
         if Ch not in ' ' | ASCII.HT | ASCII.CR | ASCII.LF then
            return S;
         end if;
      end loop;
      return "";
   end Inside;

   function Load (Path : String) return Book_Config is
      C : Book_Config;
   begin
      if Path = "" or else not Ada.Directories.Exists (Path) then
         return C;
      end if;

      declare
         Root   : Book_Conf_Grammar.Hyper_book_Type;
         Marked : Boolean := False;
      begin
         begin
            Root := Book_Conf_Grammar.Parser.Parse_Text (Files.Read (Path));
         exception
            when E : Book_Conf_Grammar.Parser.Parse_Error =>
               raise Config_Error with
                 Path & ": " & Ada.Exceptions.Exception_Message (E);
         end;

         --  a directive that is given twice: the first one wins, as before
         for Item of Root.Hyper_book_1 loop
            if Item.Hyper_mark /= null then
               if not Marked then
                  Marked := True;
                  C.Watermark := To_Unbounded_String (Inside (To_String (Item.Hyper_mark.Hyper_raw)));
               end if;
            else
            declare
               It : constant Book_Conf_Grammar.Hyper_entry_Access := Item.Hyper_entry;
               K : constant String := To_String (It.Hyper_key);
               V : constant Unbounded_String :=
                 To_Unbounded_String (Item_Text (It));
            begin
               if It.Hyper_body /= null and then It.Hyper_body.Hyper_block /= null then
                  declare
                     B : Book_Conf_Grammar.Hyper_block_Type renames
                       It.Hyper_body.Hyper_block.all;
                  begin
                     if K = "build" and then Length (C.Outline) = 0 then
                        C.Outline    := To_Unbounded_String (Block_Text (B, "outline"));
                        C.Src        := To_Unbounded_String (Block_Text (B, "src"));
                        C.Out_Dir    := To_Unbounded_String (Block_Text (B, "out"));
                        C.Template   := To_Unbounded_String (Block_Text (B, "template"));
                        C.Html_Template := To_Unbounded_String (Block_Text (B, "html-template"));
                        C.Number_Map := To_Unbounded_String (Block_Text (B, "number-map"));
                        C.Literal_Code := To_Unbounded_String (Block_Text (B, "literal-code"));
                        C.Markdown_Out := To_Unbounded_String (Block_Text (B, "markdown-out"));
                        C.Cf_Label := To_Unbounded_String (Block_Text (B, "cf"));
                        C.Page_Word := To_Unbounded_String (Block_Text (B, "page-word"));
                        C.Xref_Pages := To_Unbounded_String (Block_Text (B, "xref-pages"));
                     elsif K = "set" and then not C.Set_Present then
                        C.Set_Present := True;
                        C.Set_Title := To_Unbounded_String (Block_Text (B, "title"));
                        C.Set_Subtitle := To_Unbounded_String (Block_Text (B, "subtitle"));
                        C.Set_Author := To_Unbounded_String (Block_Text (B, "author"));
                        C.Set_Year := To_Unbounded_String (Block_Text (B, "year"));
                        C.Set_Contents := To_Unbounded_String (Block_Text (B, "contents"));
                        C.Set_Half_Title := To_Unbounded_String (Block_Text (B, "half-title"));
                        C.Set_Template := To_Unbounded_String (Block_Text (B, "template"));
                        C.Set_Html_Template := To_Unbounded_String (Block_Text (B, "html-template"));
                        C.Set_Slug := To_Unbounded_String (Block_Text (B, "slug"));
                        C.Notes_Numbering := To_Unbounded_String (Block_Text (B, "notes-numbering"));
                        C.Cite_Style := To_Unbounded_String (Block_Text (B, "cite-style"));
                     elsif K = "volumes" and then C.Volumes.Is_Empty then
                        for Vi of B.Hyper_block_1 loop
                           if Vi.Hyper_entry /= null and then Vi.Hyper_entry.Hyper_body /= null
                             and then Vi.Hyper_entry.Hyper_body.Hyper_block /= null
                           then
                              declare
                                 VB : Book_Conf_Grammar.Hyper_block_Type renames Vi.Hyper_entry.Hyper_body.Hyper_block.all;
                              begin
                                 C.Volumes.Append
                                   (Volume_Config'
                                      (Uuid          => To_Unbounded_String (Outline.Canonical_Id (To_String (Vi.Hyper_entry.Hyper_key))),
                                       Slug          => To_Unbounded_String (Block_Text (VB, "slug")),
                                       Src           => To_Unbounded_String (Block_Text (VB, "src")),
                                       Template      => To_Unbounded_String (Block_Text (VB, "template")),
                                       Html_Template => To_Unbounded_String (Block_Text (VB, "html-template")),
                                       Cover_Src     => To_Unbounded_String (Block_Text (VB, "cover-src")),
                                       Cover_Out     => To_Unbounded_String (Block_Text (VB, "cover")),
                                       Description   => To_Unbounded_String (Block_Text (VB, "description")),
                                       Readme        => To_Unbounded_String (Block_Text (VB, "readme"))));
                              end;
                           end if;
                        end loop;
                     elsif K = "print" and then not C.Print_Present then
                        Read_Print (C, B, Path);
                     elsif K = "cover" and then Length (C.Cover_Src) = 0 then
                        C.Cover_Src := To_Unbounded_String (Block_Text (B, "source"));
                        C.Cover_Out := To_Unbounded_String (Block_Text (B, "output"));
                        C.Cover_Printer := To_Unbounded_String (Block_Text (B, "printer"));
                        C.Cover_Paper := To_Unbounded_String (Block_Text (B, "paper"));
                     end if;
                  end;
               elsif K = "title" and then Length (C.Title) = 0 then
                  C.Title := V;
               elsif K = "subtitle" and then Length (C.Subtitle) = 0 then
                  C.Subtitle := V;
               elsif K = "tagline" and then Length (C.Tagline) = 0 then
                  C.Tagline := V;
               elsif K = "author" and then Length (C.Author) = 0 then
                  C.Author := V;
               elsif K = "year" and then Length (C.Year) = 0 then
                  C.Year := V;
               elsif K = "publisher" and then Length (C.Publisher) = 0 then
                  C.Publisher := V;
               elsif K = "city" and then Length (C.City) = 0 then
                  C.City := V;
               elsif K = "isbn" and then Length (C.Isbn) = 0 then
                  C.Isbn := V;
               elsif K = "slug" and then Length (C.Slug) = 0 then
                  C.Slug := V;
               end if;
            end;
            end if;
         end loop;
      end;

      return C;
   end Load;

end Config;
