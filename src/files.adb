--  files.adb — raw byte file I/O: whole files through a stream, in heap buffers (so that a file of
--  hundreds of megabytes does not meet the stack limit).

with Ada.IO_Exceptions;
with Ada.Streams.Stream_IO;
with Ada.Strings.Unbounded.Aux;

package body Files is

   use Ada.Streams;

   function Chars (T : Text) return Ada.Strings.Unbounded.Aux.Big_String_Access is
      Big : Ada.Strings.Unbounded.Aux.Big_String_Access;
      Len : Natural;
   begin
      Ada.Strings.Unbounded.Aux.Get_String (T, Big, Len);
      return Big;
   end Chars;

   function Read_Text (Path : String) return Text is
      F : Stream_IO.File_Type;
      T : Text;
   begin
      Stream_IO.Open (F, Stream_IO.In_File, Path);
      declare
         Len : constant Natural := Natural (Stream_IO.Size (F));

         procedure Fill (S : out String) is      --  the bytes are read straight into the text's own buffer
            Buf  : Stream_Element_Array (1 .. Stream_Element_Offset (S'Length));
            for Buf'Address use S'Address;
            pragma Import (Ada, Buf);
            Last : Stream_Element_Offset;
         begin
            Stream_IO.Read (F, Buf, Last);
            if Natural (Last) /= S'Length then
               raise Ada.IO_Exceptions.Data_Error with Path & ": short read";
            end if;
         end Fill;
      begin
         if Len > 0 then
            Ada.Strings.Unbounded.Aux.Set_String (T, Len, Fill'Access);
         end if;
         Stream_IO.Close (F);
         return T;
      end;
   exception
      when others =>
         if Stream_IO.Is_Open (F) then
            Stream_IO.Close (F);
         end if;
         raise;
   end Read_Text;

   function Read (Path : String) return String is
      T : constant Text := Read_Text (Path);
   begin
      return Chars (T) (1 .. Ada.Strings.Unbounded.Length (T));
   end Read;

   procedure Write (Path : String; Content : String) is
      F : Stream_IO.File_Type;
   begin
      Stream_IO.Create (F, Stream_IO.Out_File, Path);
      if Content'Length > 0 then
         declare
            Buf : Stream_Element_Array (1 .. Stream_Element_Offset (Content'Length));
            for Buf'Address use Content'Address;      --  written from the caller's characters, with no copy
            pragma Import (Ada, Buf);
         begin
            Stream_IO.Write (F, Buf);
         end;
      end if;
      Stream_IO.Close (F);
   end Write;

   procedure Write_Text (Path : String; T : Text) is
   begin
      Write (Path, Chars (T) (1 .. Ada.Strings.Unbounded.Length (T)));
   end Write_Text;

end Files;
