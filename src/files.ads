--  files.ads — raw byte file I/O, so the emitted Typst and CSV are byte-for-
--  byte what render.py writes (no newline translation, no encoding surprises).
--
--  A chapter, a book.typ or an index can be hundreds of kilobytes or more, and an Ada String of that size
--  lives on the stack when it is a local or a function result.  Texts of that kind are therefore held on the
--  heap, as a Text (an Unbounded_String), and looked at through Chars, which is the buffer itself, not a copy:
--
--     Src  : constant Files.Text := Files.Read_Text (Path);
--     Text : String renames Files.Chars (Src) (1 .. Length (Src));   --  no copy; slice it, pass it as an in parameter
--
--  Read returns a String and is for small files (configuration, one line of a capture).

with Ada.Strings.Unbounded.Aux;

package Files is

   subtype Text is Ada.Strings.Unbounded.Unbounded_String;

   --  Read a whole file as raw bytes (a small file: the result is a stack String).
   function Read (Path : String) return String;

   --  Read a whole file as raw bytes into a heap Text, with no copy through the stack.
   function Read_Text (Path : String) return Text;

   --  The characters of T where they are: Chars (T) (1 .. Length (T)).  Valid while T is, until T is changed.
   function Chars (T : Text) return Ada.Strings.Unbounded.Aux.Big_String_Access;

   --  Write Content to Path as raw bytes, truncating any existing file.
   procedure Write (Path : String; Content : String);

   --  The same for a Text: written from its own buffer.
   procedure Write_Text (Path : String; T : Text);

end Files;
