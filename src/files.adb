--  files.adb — raw byte file I/O: whole files through a stream, in heap buffers (so that a file of
--  hundreds of megabytes does not meet the stack limit).

with Ada.Streams.Stream_IO;
with Ada.Unchecked_Deallocation;

package body Files is

   use Ada.Streams;

   type Element_Access is access Stream_Element_Array;
   type String_Access is access String;
   procedure Free is new Ada.Unchecked_Deallocation (Stream_Element_Array, Element_Access);
   procedure Free is new Ada.Unchecked_Deallocation (String, String_Access);

   function Read (Path : String) return String is
      F : Stream_IO.File_Type;
   begin
      Stream_IO.Open (F, Stream_IO.In_File, Path);
      declare
         Len  : constant Natural := Natural (Stream_IO.Size (F));
         Str  : String_Access := new String (1 .. Len);
         Buf  : Stream_Element_Array (1 .. Stream_Element_Offset (Len));
         for Buf'Address use Str.all'Address;     --  the bytes are read straight into the string
         pragma Import (Ada, Buf);
         Last : Stream_Element_Offset;
      begin
         Stream_IO.Read (F, Buf, Last);
         Stream_IO.Close (F);
         declare
            Result : constant String := Str (1 .. Natural (Last));
         begin
            Free (Str);
            return Result;
         end;
      end;
   exception
      when others =>
         if Stream_IO.Is_Open (F) then
            Stream_IO.Close (F);
         end if;
         raise;
   end Read;

   procedure Write (Path : String; Content : String) is
      F   : Stream_IO.File_Type;
      Buf : Element_Access := new Stream_Element_Array (1 .. Stream_Element_Offset (Content'Length));
   begin
      for I in Content'Range loop
         Buf (Stream_Element_Offset (I - Content'First + 1)) := Stream_Element (Character'Pos (Content (I)));
      end loop;
      Stream_IO.Create (F, Stream_IO.Out_File, Path);
      Stream_IO.Write (F, Buf.all);
      Stream_IO.Close (F);
      Free (Buf);
   end Write;

end Files;
