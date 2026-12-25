--  shell.adb — run an external command, optionally capturing its output.

with Ada.Directories;
with Ada.Environment_Variables;
with Ada.Strings;
with Ada.Strings.Fixed;

with GNAT.OS_Lib;

with Files;

package body Shell is

   use GNAT.OS_Lib;

   function Make_Capture_Path return String is
      Tmp_Dir : constant String := Ada.Environment_Variables.Value ("TMPDIR", Default => "");
      Run_Dir : constant String := Ada.Environment_Variables.Value ("XDG_RUNTIME_DIR", Default => "");
      Base    : constant String :=
        (if Tmp_Dir'Length > 0 then Tmp_Dir
         elsif Run_Dir'Length > 0 then Run_Dir
         else ".");
      Pid_Img : constant String :=
        Ada.Strings.Fixed.Trim (Integer'Image (Pid_To_Integer (Current_Process_Id)), Ada.Strings.Left);
   begin
      if Base (Base'Last) = '/' then
         return Base & ".buildabook-capture-" & Pid_Img;
      else
         return Base & "/.buildabook-capture-" & Pid_Img;
      end if;
   end Make_Capture_Path;

   function Spawn (Command_Line : String) return Integer is
      Pid     : Process_Id;
      Wpid    : Process_Id;
      Success : Boolean;
   begin
      Pid := Non_Blocking_Spawn
        ("/bin/sh",
         Argument_List'(1 => new String'("-c"), 2 => new String'(Command_Line)));
      if Pid = Invalid_Pid then
         return -1;
      end if;
      Wait_Process (Wpid, Success);
      return (if Success then 0 else 1);
   end Spawn;

   function Run (Command_Line : String) return Integer is
   begin
      return Spawn (Command_Line);
   end Run;

   function Capture (Command_Line : String) return String is
      Capture_Path : constant String := Make_Capture_Path;
      Status       : Integer;
   begin
      if Ada.Directories.Exists (Capture_Path) then
         Ada.Directories.Delete_File (Capture_Path);
      end if;
      Status := Spawn
        (Command_Line & " > " & Capture_Path & " 2>&1");
      if Status = -1 then
         if Ada.Directories.Exists (Capture_Path) then
            Ada.Directories.Delete_File (Capture_Path);
         end if;
         return "";
      end if;
      if not Ada.Directories.Exists (Capture_Path) then
         return "";
      end if;
      declare
         Text : constant String := Files.Read (Capture_Path);
      begin
         Ada.Directories.Delete_File (Capture_Path);
         return Text;
      end;
   exception
      when others =>
         if Ada.Directories.Exists (Capture_Path) then
            Ada.Directories.Delete_File (Capture_Path);
         end if;
         raise;
   end Capture;

end Shell;
