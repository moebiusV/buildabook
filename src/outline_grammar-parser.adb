
with Interfaces;
with Ada.Unchecked_Deallocation;

package body Outline_Grammar.Parser is

   use Ada.Strings.Unbounded;
   use Interfaces;   function Scan_Word (S : String; Pos, Len : Natural) return Natural is
      I : Natural := Pos;
   begin
      if I > Len
        or else S (I) not in 'a' .. 'z' | 'A' .. 'Z' | '_' | '-'
      then
         return 0;
      end if;
      I := I + 1;
      while I <= Len
        and then S (I) in 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' | '-' | '.'
      loop
         I := I + 1;
      end loop;
      return I - Pos;
   end Scan_Word;

   function Scan_Int (S : String; Pos, Len : Natural) return Natural is
      I     : Natural := Pos;
      Start : Natural;
   begin
      if I < Len and then S (I) = '-' and then S (I + 1) in '0' .. '9' then
         I := I + 1;
      end if;
      Start := I;
      while I <= Len and then S (I) in '0' .. '9' loop
         I := I + 1;
      end loop;
      return (if I > Start then I - Pos else 0);
   end Scan_Int;

   function Scan_Str (S : String; Pos, Len : Natural) return Natural is
      I : Natural;
   begin
      if Pos > Len or else S (Pos) /= '"' then
         return 0;
      end if;
      I := Pos + 1;
      while I <= Len and then S (I) /= '"' loop
         if S (I) = '\' and then I < Len then
            I := I + 1;
         end if;
         I := I + 1;
      end loop;
      if I > Len then
         return 0;
      end if;
      return I + 1 - Pos;
   end Scan_Str;

   function Decode_Utf8 (S : String; Pos, Len : Natural; Cp : out Natural) return Natural is
      B0 : Unsigned_32;
      N  : Natural := 0;
      C  : Unsigned_32 := 0;
      B  : Unsigned_32;
   begin
      Cp := 0;
      if Pos > Len then return 0; end if;
      B0 := Unsigned_32 (Character'Pos (S (Pos)));
      if B0 < 16#80# then
         Cp := Natural (B0); return 1;
      elsif (B0 and 16#E0#) = 16#C0# then N := 2; C := B0 and 16#1F#;
      elsif (B0 and 16#F0#) = 16#E0# then N := 3; C := B0 and 16#0F#;
      elsif (B0 and 16#F8#) = 16#F0# then N := 4; C := B0 and 16#07#;
      else return 0;
      end if;
      if Pos + N - 1 > Len then return 0; end if;
      for J in 1 .. N - 1 loop
         B := Unsigned_32 (Character'Pos (S (Pos + J)));
         if (B and 16#C0#) /= 16#80# then return 0; end if;
         C := C * 16#40# or (B and 16#3F#);
      end loop;
      Cp := Natural (C); return N;
   end Decode_Utf8;

   function Scan_Hyper_shift (S : String; Pos, Len : Natural) return Natural is
      Cp   : Natural;
      N    : Natural;
      Best : Natural := 0;
      Off  : Natural;
      Ok   : Boolean;
   begin
      Off := 0;
      Ok := True;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 115 and then Cp <= 115);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok then
         declare
            Cnt : Natural := 0;
         begin
            loop
               declare
                  Br    : Natural := 0;
                  O     : Natural;
                  Match : Boolean;
               begin
                  O := 0;
                  Match := True;
                  if Match then
                     N := Decode_Utf8 (S, Pos + Off + O, Len, Cp);
                     Match := N > 0 and then (Cp >= 97 and then Cp <= 122);
                     if Match then O := O + N; end if;
                  end if;
                  if Match and then O > Br then Br := O; end if;
                  exit when Br = 0;
                  Off := Off + Br;
                  Cnt := Cnt + 1;
               end;
            end loop;
         end;
      end if;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 43 and then Cp <= 43);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok and then Off > Best then Best := Off; end if;
      Off := 0;
      Ok := True;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 115 and then Cp <= 115);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok then
         declare
            Cnt : Natural := 0;
         begin
            loop
               declare
                  Br    : Natural := 0;
                  O     : Natural;
                  Match : Boolean;
               begin
                  O := 0;
                  Match := True;
                  if Match then
                     N := Decode_Utf8 (S, Pos + Off + O, Len, Cp);
                     Match := N > 0 and then (Cp >= 97 and then Cp <= 122);
                     if Match then O := O + N; end if;
                  end if;
                  if Match and then O > Br then Br := O; end if;
                  exit when Br = 0;
                  Off := Off + Br;
                  Cnt := Cnt + 1;
               end;
            end loop;
         end;
      end if;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 45 and then Cp <= 45);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok and then Off > Best then Best := Off; end if;
      return Best;
   end Scan_Hyper_shift;

   function Scan_Hyper_value (S : String; Pos, Len : Natural) return Natural is
      type Table is array (Natural range <>) of Natural;
      Lo    : constant Table := (33, 1, 11, 14, 1, 1);
      Hi    : constant Table := (1114111, 9, 12, 1114111, 0, 0);
      To    : constant Table := (1, 1, 1, 1, 0, 0);
      First : constant Table := (0, 1, 4);
      Acc   : constant Table := (1, 1, 0);
      I     : Natural := Pos;
      Best  : Natural := 0;
      St    : Natural := 0;
      Cp, N, K : Natural;
   begin
      loop
         if Acc (St) /= 0 then Best := I - Pos; end if;
         exit when I > Len;
         N := Decode_Utf8 (S, I, Len, Cp);
         exit when N = 0;
         K := First (St);
         while K < First (St + 1)
           and then not (Cp >= Lo (K) and then Cp <= Hi (K))
         loop
            K := K + 1;
         end loop;
         exit when K = First (St + 1);
         St := To (K);
         I := I + N;
      end loop;
      return Best;
   end Scan_Hyper_value;

   function Scan_Hyper_line_end (S : String; Pos, Len : Natural) return Natural is
      Cp  : Natural;
      N   : Natural;
      Off : Natural := 0;
   begin
      N := Decode_Utf8 (S, Pos + Off, Len, Cp);
      if N = 0 or else not (Cp >= 10 and then Cp <= 10) then return 0; end if;
      Off := Off + N;
      return Off;
   end Scan_Hyper_line_end;

   function Scan_Hyper_prefix (S : String; Pos, Len : Natural) return Natural is
      Cp   : Natural;
      N    : Natural;
      Best : Natural := 0;
      Off  : Natural;
      Ok   : Boolean;
   begin
      Off := 0;
      Ok := True;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 99 and then Cp <= 99);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 104 and then Cp <= 104);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 97 and then Cp <= 97);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 112 and then Cp <= 112);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok and then Off > Best then Best := Off; end if;
      Off := 0;
      Ok := True;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 112 and then Cp <= 112);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 97 and then Cp <= 97);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 114 and then Cp <= 114);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 116 and then Cp <= 116);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok and then Off > Best then Best := Off; end if;
      Off := 0;
      Ok := True;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 115 and then Cp <= 115);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 101 and then Cp <= 101);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 99 and then Cp <= 99);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok and then Off > Best then Best := Off; end if;
      Off := 0;
      Ok := True;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 102 and then Cp <= 102);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 105 and then Cp <= 105);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 103 and then Cp <= 103);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok and then Off > Best then Best := Off; end if;
      Off := 0;
      Ok := True;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 100 and then Cp <= 100);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 105 and then Cp <= 105);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 118 and then Cp <= 118);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok and then Off > Best then Best := Off; end if;
      Off := 0;
      Ok := True;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 102 and then Cp <= 102);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 114 and then Cp <= 114);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 111 and then Cp <= 111);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 110 and then Cp <= 110);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 116 and then Cp <= 116);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok and then Off > Best then Best := Off; end if;
      Off := 0;
      Ok := True;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 117 and then Cp <= 117);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 110 and then Cp <= 110);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 108 and then Cp <= 108);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 105 and then Cp <= 105);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 115 and then Cp <= 115);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 116 and then Cp <= 116);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 101 and then Cp <= 101);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 100 and then Cp <= 100);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok and then Off > Best then Best := Off; end if;
      Off := 0;
      Ok := True;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 118 and then Cp <= 118);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 111 and then Cp <= 111);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 108 and then Cp <= 108);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok and then Off > Best then Best := Off; end if;
      Off := 0;
      Ok := True;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 99 and then Cp <= 99);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok and then Off > Best then Best := Off; end if;
      Off := 0;
      Ok := True;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 112 and then Cp <= 112);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok and then Off > Best then Best := Off; end if;
      Off := 0;
      Ok := True;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 97 and then Cp <= 97);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok and then Off > Best then Best := Off; end if;
      Off := 0;
      Ok := True;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 100 and then Cp <= 100);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok and then Off > Best then Best := Off; end if;
      Off := 0;
      Ok := True;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 110 and then Cp <= 110);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok and then Off > Best then Best := Off; end if;
      Off := 0;
      Ok := True;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 117 and then Cp <= 117);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok and then Off > Best then Best := Off; end if;
      Off := 0;
      Ok := True;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 115 and then Cp <= 115);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok and then Off > Best then Best := Off; end if;
      Off := 0;
      Ok := True;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 118 and then Cp <= 118);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok and then Off > Best then Best := Off; end if;
      Off := 0;
      Ok := True;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 102 and then Cp <= 102);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok and then Off > Best then Best := Off; end if;
      return Best;
   end Scan_Hyper_prefix;

   function Scan_Hyper_uuid (S : String; Pos, Len : Natural) return Natural is
      Cp  : Natural;
      N   : Natural;
      Off : Natural := 0;
   begin
      N := Decode_Utf8 (S, Pos + Off, Len, Cp);
      if N = 0 or else not (Cp >= 105 and then Cp <= 105) then return 0; end if;
      Off := Off + N;
      N := Decode_Utf8 (S, Pos + Off, Len, Cp);
      if N = 0 or else not (Cp >= 100 and then Cp <= 100) then return 0; end if;
      Off := Off + N;
      declare
         Cnt : Natural := 0;
      begin
         loop
            declare
               Br    : Natural := 0;
               O     : Natural;
               Match : Boolean;
            begin
               O := 0;
               Match := True;
               if Match then
                  N := Decode_Utf8 (S, Pos + Off + O, Len, Cp);
                  Match := N > 0 and then (Cp >= 48 and then Cp <= 57);
                  if Match then O := O + N; end if;
               end if;
               if Match and then O > Br then Br := O; end if;
               exit when Br = 0;
               Off := Off + Br;
               Cnt := Cnt + 1;
            end;
         end loop;
         if Cnt < 1 then return 0; end if;
      end;
      declare
         Cnt : Natural := 0;
      begin
         loop
            declare
               Br    : Natural := 0;
               O     : Natural;
               Match : Boolean;
            begin
               O := 0;
               Match := True;
               if Match then
                  N := Decode_Utf8 (S, Pos + Off + O, Len, Cp);
                  Match := N > 0 and then (Cp >= 45 and then Cp <= 45);
                  if Match then O := O + N; end if;
               end if;
               if Match and then O > Br then Br := O; end if;
               O := 0;
               Match := True;
               if Match then
                  N := Decode_Utf8 (S, Pos + Off + O, Len, Cp);
                  Match := N > 0 and then (Cp >= 48 and then Cp <= 57);
                  if Match then O := O + N; end if;
               end if;
               if Match and then O > Br then Br := O; end if;
               O := 0;
               Match := True;
               if Match then
                  N := Decode_Utf8 (S, Pos + Off + O, Len, Cp);
                  Match := N > 0 and then (Cp >= 97 and then Cp <= 122);
                  if Match then O := O + N; end if;
               end if;
               if Match and then O > Br then Br := O; end if;
               exit when Br = 0;
               Off := Off + Br;
               Cnt := Cnt + 1;
            end;
         end loop;
      end;
      return Off;
   end Scan_Hyper_uuid;

   function Scan_Ws (S : String; Pos, Len : Natural) return Natural is
      Cp   : Natural;
      N    : Natural;
      Best : Natural := 0;
      Off  : Natural;
      Ok   : Boolean;
   begin
      Off := 0;
      Ok := True;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 32 and then Cp <= 32);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok and then Off > Best then Best := Off; end if;
      Off := 0;
      Ok := True;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 9 and then Cp <= 9);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok and then Off > Best then Best := Off; end if;
      Off := 0;
      Ok := True;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 13 and then Cp <= 13);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok and then Off > Best then Best := Off; end if;
      Off := 0;
      Ok := True;
      if Ok then
         N := Decode_Utf8 (S, Pos + Off, Len, Cp);
         Ok := N > 0 and then (Cp >= 35 and then Cp <= 35);
         if Ok then Off := Off + N; end if;
      end if;
      if Ok then
         declare
            Cnt : Natural := 0;
         begin
            loop
               declare
                  Br    : Natural := 0;
                  O     : Natural;
                  Match : Boolean;
               begin
                  O := 0;
                  Match := True;
                  if Match then
                     N := Decode_Utf8 (S, Pos + Off + O, Len, Cp);
                     Match := N > 0 and then (Cp >= 1 and then Cp <= 9);
                     if Match then O := O + N; end if;
                  end if;
                  if Match and then O > Br then Br := O; end if;
                  O := 0;
                  Match := True;
                  if Match then
                     N := Decode_Utf8 (S, Pos + Off + O, Len, Cp);
                     Match := N > 0 and then (Cp >= 11 and then Cp <= 12);
                     if Match then O := O + N; end if;
                  end if;
                  if Match and then O > Br then Br := O; end if;
                  O := 0;
                  Match := True;
                  if Match then
                     N := Decode_Utf8 (S, Pos + Off + O, Len, Cp);
                     Match := N > 0 and then (Cp >= 14 and then Cp <= 1114111);
                     if Match then O := O + N; end if;
                  end if;
                  if Match and then O > Br then Br := O; end if;
                  exit when Br = 0;
                  Off := Off + Br;
                  Cnt := Cnt + 1;
               end;
            end loop;
         end;
      end if;
      if Ok and then Off > Best then Best := Off; end if;
      return Best;
   end Scan_Ws;

   function Scan_Hyper_COLON (S : String; Pos, Len : Natural) return Natural is
      Cp  : Natural;
      N   : Natural;
      Off : Natural := 0;
   begin
      N := Decode_Utf8 (S, Pos + Off, Len, Cp);
      if N = 0 or else not (Cp >= 58 and then Cp <= 58) then return 0; end if;
      Off := Off + N;
      return Off;
   end Scan_Hyper_COLON;

   function Scan_Hyper_content_1 (S : String; Pos, Len : Natural) return Natural is
      type Table is array (Natural range <>) of Natural;
      Lo    : constant Table := (49, 1, 1);
      Hi    : constant Table := (57, 0, 0);
      To    : constant Table := (1, 0, 0);
      First : constant Table := (0, 1, 1);
      Acc   : constant Table := (1, 1, 0);
      I     : Natural := Pos;
      Best  : Natural := 0;
      St    : Natural := 0;
      Cp, N, K : Natural;
   begin
      loop
         if Acc (St) /= 0 then Best := I - Pos; end if;
         exit when I > Len;
         N := Decode_Utf8 (S, I, Len, Cp);
         exit when N = 0;
         K := First (St);
         while K < First (St + 1)
           and then not (Cp >= Lo (K) and then Cp <= Hi (K))
         loop
            K := K + 1;
         end loop;
         exit when K = First (St + 1);
         St := To (K);
         I := I + N;
      end loop;
      return Best;
   end Scan_Hyper_content_1;

   function Scan_Hyper_content_2 (S : String; Pos, Len : Natural) return Natural is
      type Table is array (Natural range <>) of Natural;
      Lo    : constant Table := (33, 1, 11, 14, 1, 1);
      Hi    : constant Table := (1114111, 9, 12, 1114111, 0, 0);
      To    : constant Table := (1, 1, 1, 1, 0, 0);
      First : constant Table := (0, 1, 4);
      Acc   : constant Table := (1, 1, 0);
      I     : Natural := Pos;
      Best  : Natural := 0;
      St    : Natural := 0;
      Cp, N, K : Natural;
   begin
      loop
         if Acc (St) /= 0 then Best := I - Pos; end if;
         exit when I > Len;
         N := Decode_Utf8 (S, I, Len, Cp);
         exit when N = 0;
         K := First (St);
         while K < First (St + 1)
           and then not (Cp >= Lo (K) and then Cp <= Hi (K))
         loop
            K := K + 1;
         end loop;
         exit when K = First (St + 1);
         St := To (K);
         I := I + N;
      end loop;
      return Best;
   end Scan_Hyper_content_2;

   function Scan_Hyper_directive_1 (S : String; Pos, Len : Natural) return Natural is
      type Table is array (Natural range <>) of Natural;
      Lo    : constant Table := (49, 1, 1);
      Hi    : constant Table := (57, 0, 0);
      To    : constant Table := (1, 0, 0);
      First : constant Table := (0, 1, 1);
      Acc   : constant Table := (1, 1, 0);
      I     : Natural := Pos;
      Best  : Natural := 0;
      St    : Natural := 0;
      Cp, N, K : Natural;
   begin
      loop
         if Acc (St) /= 0 then Best := I - Pos; end if;
         exit when I > Len;
         N := Decode_Utf8 (S, I, Len, Cp);
         exit when N = 0;
         K := First (St);
         while K < First (St + 1)
           and then not (Cp >= Lo (K) and then Cp <= Hi (K))
         loop
            K := K + 1;
         end loop;
         exit when K = First (St + 1);
         St := To (K);
         I := I + N;
      end loop;
      return Best;
   end Scan_Hyper_directive_1;

   type Text_Access is access constant String;

   type Alt_List is array (1 .. 16) of Unbounded_String;
   type Rule_Stack is array (1 .. 24) of Natural;

   --  The parser reads the text itself: a position in it, no token array.
   type Parser is record
      Text : Text_Access;
      Pos  : Natural := 1;
      Last : Natural := Natural'Last;   --  the input is cut here for a trial parse (`a - b`)
      Failed : Boolean := False;        --  a parse that failed returns at once, up to whoever tries the next way
      --  The farthest failure (Err_Pos, 0 while there is none): what could have stood
      --  there, each told once, and the rules being read then and where each began.
      Err_Pos    : Natural := 0;
      Alt_N      : Natural := 0;
      Alts       : Alt_List;
      More       : Boolean := False;
      Depth      : Natural := 0;
      Stk        : Rule_Stack := (others => 0);
      Stkpos     : Rule_Stack := (others => 0);
      Err_Depth  : Natural := 0;
      Err_Stk    : Rule_Stack := (others => 0);
      Err_Stkpos : Rule_Stack := (others => 0);
   end record;

   --  A rule is being read from here (and not any more, when it returns).
   procedure Enter (P : in out Parser; Rule : Positive) is
   begin
      if P.Depth < 24 then
         P.Stk (P.Depth + 1) := Rule;
         P.Stkpos (P.Depth + 1) := P.Pos;
      end if;
      P.Depth := P.Depth + 1;
   end Enter;

   function Limit (P : Parser) return Natural is
     (Natural'Min (P.Last, P.Text'Last));

   Spaces : constant String :=
     "                                                                ";

   --  What stands at the position, for an error message: the bareword that
   --  starts there, else the one character, else the end of the text.
   function Found (P : Parser; At_Pos : Natural) return String is
      Last : constant Natural := P.Text'Last;
      I    : Natural := At_Pos;

      function Word_Char (C : Character) return Boolean is
        (C in 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' | '-' | '.');
   begin
      if At_Pos > Last then
         return "end of input";
      end if;
      if Word_Char (P.Text (I)) then
         while I <= Last and then Word_Char (P.Text (I)) loop
            I := I + 1;
         end loop;
         return P.Text (At_Pos .. I - 1);
      end if;
      return P.Text (At_Pos .. At_Pos);
   end Found;

   --  Keep the farthest failure, and at the same place what else could have stood
   --  there; the message is made of them when the whole parse has failed (Render).
   procedure Fail (P : in out Parser; Expected : String) is
   begin
      if P.Err_Pos = 0 or else P.Pos > P.Err_Pos then
         P.Err_Pos := P.Pos;
         P.Alt_N := 1;
         P.Alts (1) := To_Unbounded_String (Expected);
         P.More := False;
         P.Err_Depth := Natural'Min (P.Depth, 24);
         P.Err_Stk := P.Stk;
         P.Err_Stkpos := P.Stkpos;
      elsif P.Pos = P.Err_Pos then
         declare
            Seen : Boolean := P.Alt_N >= 16 and then P.More;   --  a full list that has said "and more" cannot change
         begin
            for I in 1 .. P.Alt_N loop
               exit when Seen;
               if P.Alts (I) = Expected then   --  no string is made to compare
                  Seen := True;
               end if;
            end loop;
            if not Seen then
               if P.Alt_N < 16 then
                  P.Alt_N := P.Alt_N + 1;
                  P.Alts (P.Alt_N) := To_Unbounded_String (Expected);
               else
                  P.More := True;
               end if;
            end if;
         end;
      end if;
      P.Failed := True;   --  not raised: GNAT unwinds in microseconds, and a parse fails more often than it succeeds
   end Fail;

   --  A punctuation- or digit-led literal: compare bytes at the position (a
   --  prefix is correct there, e.g. "-" in "-5", "0x" in "0x1F").
   procedure Expect_Lit (P : in out Parser; Lit : String) is
   begin
      if P.Pos + Lit'Length - 1 <= Limit (P)
        and then P.Text (P.Pos .. P.Pos + Lit'Length - 1) = Lit
      then
         P.Pos := P.Pos + Lit'Length;
      else
         Fail (P, "`" & Lit & "`");
      end if;
   end Expect_Lit;

   --  A keyword: the whole bareword at the position must be the literal, so
   --  `in` does not match the front of `input`.
   procedure Expect_Word (P : in out Parser; Lit : String) is
      N : constant Natural := Scan_Word (P.Text.all, P.Pos, Limit (P));
   begin
      if N = Lit'Length and then P.Text (P.Pos .. P.Pos + N - 1) = Lit then
         P.Pos := P.Pos + N;
      else
         Fail (P, "`" & Lit & "`");
      end if;
   end Expect_Word;

   --  Skip what the grammar calls whitespace, one match at a time.
   procedure Skip_Ws (P : in out Parser) is
      N : Natural;
   begin
      loop
         N := Scan_Ws (P.Text.all, P.Pos, Limit (P));
         exit when N = 0;
         P.Pos := P.Pos + N;
      end loop;
   end Skip_Ws;

   --  The content of a quoted string: strip the quotes, and drop a backslash
   --  (keeping the character after it) or a backslash-newline.
   function Str_Value (S : String) return Unbounded_String is
      R : Unbounded_String;
      I : Natural := S'First + 1;
   begin
      while I < S'Last loop
         if S (I) = '\' and then I + 1 < S'Last then
            I := I + 1;
            if S (I) /= ASCII.LF then
               Append (R, S (I));
            end if;
         else
            Append (R, S (I));
         end if;
         I := I + 1;
      end loop;
      return R;
   end Str_Value;

   function Is_Keyword (S : String) return Boolean is
   begin
      pragma Unreferenced (S);
      return False;
   end Is_Keyword;

   procedure Dealloc_Hyper_line is new Ada.Unchecked_Deallocation (Hyper_line_Type, Hyper_line_Access);
   procedure Dealloc_Hyper_entry is new Ada.Unchecked_Deallocation (Hyper_entry_Type, Hyper_entry_Access);
   procedure Dealloc_Hyper_content is new Ada.Unchecked_Deallocation (Hyper_content_Type, Hyper_content_Access);
   procedure Dealloc_Hyper_directive is new Ada.Unchecked_Deallocation (Hyper_directive_Type, Hyper_directive_Access);
   procedure Dealloc_Hyper_tail is new Ada.Unchecked_Deallocation (Hyper_tail_Type, Hyper_tail_Access);

   procedure Free_Hyper_outline (V : in out Hyper_outline_Type) is
   begin
   for K in V.First_Index .. V.Last_Index loop
      declare
         E : Hyper_line_Access := V (K);
      begin
         if E /= null then
            Free_Hyper_line (E.all);
            V.Replace_Element (K, null);
            Dealloc_Hyper_line (E);
         end if;
      end;
   end loop;
   end Free_Hyper_outline;

   procedure Free_Hyper_line (V : in out Hyper_line_Type) is
   begin
   Free_Hyper_line_1 (V.Hyper_line_1);
   end Free_Hyper_line;

   procedure Free_Hyper_entry (V : in out Hyper_entry_Type) is
   begin
   if V.Hyper_content /= null then
      Free_Hyper_content (V.Hyper_content.all);
      Dealloc_Hyper_content (V.Hyper_content);
   end if;
   if V.Hyper_directive /= null then
      Free_Hyper_directive (V.Hyper_directive.all);
      Dealloc_Hyper_directive (V.Hyper_directive);
   end if;
   end Free_Hyper_entry;

   procedure Free_Hyper_content (V : in out Hyper_content_Type) is
      pragma Unreferenced (V);
   begin
      null;
   end Free_Hyper_content;

   procedure Free_Hyper_directive (V : in out Hyper_directive_Type) is
   begin
   if V.Hyper_tail /= null then
      Free_Hyper_tail (V.Hyper_tail.all);
      Dealloc_Hyper_tail (V.Hyper_tail);
   end if;
   end Free_Hyper_directive;

   procedure Free_Hyper_tail (V : in out Hyper_tail_Type) is
      pragma Unreferenced (V);
   begin
      null;
   end Free_Hyper_tail;

   procedure Free_Hyper_line_1 (V : in out Hyper_line_1_Type) is
   begin
   for K in V.First_Index .. V.Last_Index loop
      declare
         E : Hyper_entry_Access := V (K);
      begin
         if E /= null then
            Free_Hyper_entry (E.all);
            V.Replace_Element (K, null);
            Dealloc_Hyper_entry (E);
         end if;
      end;
   end loop;
   end Free_Hyper_line_1;

   function Parse_Hyper_outline (P : in out Parser) return Hyper_outline_Type;
   function Parse_Hyper_line (P : in out Parser) return Hyper_line_Type;
   function Parse_Hyper_entry (P : in out Parser) return Hyper_entry_Type;
   function Parse_Hyper_content (P : in out Parser) return Hyper_content_Type;
   function Parse_Hyper_directive (P : in out Parser) return Hyper_directive_Type;
   function Parse_Hyper_shift (P : in out Parser) return Hyper_shift_Type;
   function Parse_Hyper_tail (P : in out Parser) return Hyper_tail_Type;
   function Parse_Hyper_value (P : in out Parser) return Hyper_value_Type;
   function Parse_Hyper_line_end (P : in out Parser) return Hyper_line_end_Type;
   function Parse_Hyper_name (P : in out Parser) return Hyper_name_Type;
   function Parse_Hyper_prefix (P : in out Parser) return Hyper_prefix_Type;
   function Parse_Hyper_uuid (P : in out Parser) return Hyper_uuid_Type;
   function Parse_Hyper_COLON (P : in out Parser) return Hyper_COLON_Type;
   function Parse_Word (P : in out Parser) return Word_Type;
   function Parse_Int (P : in out Parser) return Int_Type;
   function Parse_Str (P : in out Parser) return Str_Type;
   function Parse_Hyper_line_1 (P : in out Parser) return Hyper_line_1_Type;
   function Parse_Hyper_content_1 (P : in out Parser) return Hyper_content_1_Type;
   function Parse_Hyper_content_2 (P : in out Parser) return Hyper_content_2_Type;
   function Parse_Hyper_directive_1 (P : in out Parser) return Hyper_directive_1_Type;

   function Body_Of_Hyper_outline (P : in out Parser) return Hyper_outline_Type is
   R : Hyper_outline_Type;
   Save : Natural;
   begin
      loop
         declare
            Start : constant Natural := P.Pos;
         begin
            Skip_Ws (P);
            if P.Pos > Limit (P) then P.Pos := Start; exit; end if;
            declare V : Hyper_line_Type := Parse_Hyper_line (P); begin if P.Failed then P.Failed := False; P.Pos := Start; exit; end if; R.Append (new Hyper_line_Type'(V)); end;
         end;
      end loop;
      return R;
   end Body_Of_Hyper_outline;

   function Parse_Hyper_outline (P : in out Parser) return Hyper_outline_Type is
   begin
      Enter (P, 1);
      declare
         R : constant Hyper_outline_Type := Body_Of_Hyper_outline (P);
      begin
         P.Depth := P.Depth - 1;
         return R;
      end;
   end Parse_Hyper_outline;

   function Body_Of_Hyper_line (P : in out Parser) return Hyper_line_Type is
   R : Hyper_line_Type;
   begin
      Skip_Ws (P);
      R.Hyper_line_1 := Parse_Hyper_line_1 (P); if P.Failed then return R; end if;
      Skip_Ws (P);
      declare
         N : constant Natural := Scan_Hyper_line_end (P.Text.all, P.Pos, Limit (P));
      begin
         if N = 0 then Fail (P, "line_end"); return R; end if;
         R.Hyper_line_end := To_Unbounded_String (P.Text (P.Pos .. P.Pos + N - 1)); P.Pos := P.Pos + N;
      end;
      return R;
   end Body_Of_Hyper_line;

   function Parse_Hyper_line (P : in out Parser) return Hyper_line_Type is
   begin
      Enter (P, 2);
      declare
         R : constant Hyper_line_Type := Body_Of_Hyper_line (P);
      begin
         P.Depth := P.Depth - 1;
         return R;
      end;
   end Parse_Hyper_line;

   function Body_Of_Hyper_entry (P : in out Parser) return Hyper_entry_Type is
   R : Hyper_entry_Type;
   begin
      declare
         Save : constant Natural := P.Pos;
      begin
         declare
            R : Hyper_entry_Type;
         begin
            Skip_Ws (P);
            declare V : Hyper_content_Type := Parse_Hyper_content (P); begin if P.Failed then goto Alt_Fail_1; end if; R.Hyper_content := new Hyper_content_Type'(V); end;
            return R;
            <<Alt_Fail_1>> null;
         end;
         P.Failed := False; P.Pos := Save;
         declare
            R : Hyper_entry_Type;
         begin
            Skip_Ws (P);
            declare V : Hyper_directive_Type := Parse_Hyper_directive (P); begin if P.Failed then goto Alt_Fail_2; end if; R.Hyper_directive := new Hyper_directive_Type'(V); end;
            return R;
            <<Alt_Fail_2>> null;
         end;
         P.Failed := False; P.Pos := Save;
         declare
            R : Hyper_entry_Type;
         begin
            Skip_Ws (P);
            declare
               N : constant Natural := Scan_Hyper_shift (P.Text.all, P.Pos, Limit (P));
            begin
               if N = 0 then Fail (P, "shift"); goto Alt_Fail_3; end if;
               R.Hyper_shift := To_Unbounded_String (P.Text (P.Pos .. P.Pos + N - 1)); P.Pos := P.Pos + N;
            end;
            return R;
            <<Alt_Fail_3>> null;
         end;
         P.Failed := False; P.Pos := Save;
         P.Pos := Save;
         Fail (P, "a entry");
         return R;
      end;
   end Body_Of_Hyper_entry;

   function Parse_Hyper_entry (P : in out Parser) return Hyper_entry_Type is
   begin
      Enter (P, 3);
      declare
         R : constant Hyper_entry_Type := Body_Of_Hyper_entry (P);
      begin
         P.Depth := P.Depth - 1;
         return R;
      end;
   end Parse_Hyper_entry;

   function Body_Of_Hyper_content (P : in out Parser) return Hyper_content_Type is
   R : Hyper_content_Type;
   begin
      Skip_Ws (P);
      declare
         N : constant Natural := Scan_Hyper_prefix (P.Text.all, P.Pos, Limit (P));
      begin
         if N = 0 then Fail (P, "prefix"); return R; end if;
         R.Hyper_prefix := To_Unbounded_String (P.Text (P.Pos .. P.Pos + N - 1)); P.Pos := P.Pos + N;
      end;
      Skip_Ws (P);
      declare
         N : constant Natural := Scan_Hyper_content_1 (P.Text.all, P.Pos, Limit (P));
      begin
         R.Hyper_content_1 := To_Unbounded_String (P.Text (P.Pos .. P.Pos + N - 1)); P.Pos := P.Pos + N;
      end;
      Skip_Ws (P);
      declare
         N : constant Natural := Scan_Hyper_COLON (P.Text.all, P.Pos, Limit (P));
      begin
         if N = 0 then Fail (P, "COLON"); return R; end if;
         R.Hyper_COLON := To_Unbounded_String (P.Text (P.Pos .. P.Pos + N - 1)); P.Pos := P.Pos + N;
      end;
      Skip_Ws (P);
      declare
         N : constant Natural := Scan_Hyper_uuid (P.Text.all, P.Pos, Limit (P));
      begin
         if N = 0 then Fail (P, "uuid"); return R; end if;
         R.Hyper_uuid := To_Unbounded_String (P.Text (P.Pos .. P.Pos + N - 1)); P.Pos := P.Pos + N;
      end;
      Skip_Ws (P);
      declare
         N : constant Natural := Scan_Hyper_content_2 (P.Text.all, P.Pos, Limit (P));
      begin
         R.Hyper_content_2 := To_Unbounded_String (P.Text (P.Pos .. P.Pos + N - 1)); P.Pos := P.Pos + N;
      end;
      return R;
   end Body_Of_Hyper_content;

   function Parse_Hyper_content (P : in out Parser) return Hyper_content_Type is
   begin
      Enter (P, 4);
      declare
         R : constant Hyper_content_Type := Body_Of_Hyper_content (P);
      begin
         P.Depth := P.Depth - 1;
         return R;
      end;
   end Parse_Hyper_content;

   function Body_Of_Hyper_directive (P : in out Parser) return Hyper_directive_Type is
   R : Hyper_directive_Type;
   begin
      Skip_Ws (P);
      declare
         N : constant Natural := Scan_Hyper_prefix (P.Text.all, P.Pos, Limit (P));
      begin
         if N = 0 then Fail (P, "prefix"); return R; end if;
         R.Hyper_prefix := To_Unbounded_String (P.Text (P.Pos .. P.Pos + N - 1)); P.Pos := P.Pos + N;
      end;
      Skip_Ws (P);
      declare
         N : constant Natural := Scan_Hyper_directive_1 (P.Text.all, P.Pos, Limit (P));
      begin
         R.Hyper_directive_1 := To_Unbounded_String (P.Text (P.Pos .. P.Pos + N - 1)); P.Pos := P.Pos + N;
      end;
      Skip_Ws (P);
      declare
         N : constant Natural := Scan_Hyper_COLON (P.Text.all, P.Pos, Limit (P));
      begin
         if N = 0 then Fail (P, "COLON"); return R; end if;
         R.Hyper_COLON := To_Unbounded_String (P.Text (P.Pos .. P.Pos + N - 1)); P.Pos := P.Pos + N;
      end;
      Skip_Ws (P);
      declare V : Hyper_tail_Type := Parse_Hyper_tail (P); begin if P.Failed then return R; end if; R.Hyper_tail := new Hyper_tail_Type'(V); end;
      return R;
   end Body_Of_Hyper_directive;

   function Parse_Hyper_directive (P : in out Parser) return Hyper_directive_Type is
   begin
      Enter (P, 5);
      declare
         R : constant Hyper_directive_Type := Body_Of_Hyper_directive (P);
      begin
         P.Depth := P.Depth - 1;
         return R;
      end;
   end Parse_Hyper_directive;

   function Body_Of_Hyper_shift (P : in out Parser) return Hyper_shift_Type is
   R : Hyper_shift_Type;
   begin
      declare
         N : constant Natural := Scan_Hyper_shift (P.Text.all, P.Pos, Limit (P));
      begin
         if N = 0 then Fail (P, "shift"); return R; end if;
         R := To_Unbounded_String (P.Text (P.Pos .. P.Pos + N - 1));
         P.Pos := P.Pos + N;
         return R;
      end;
   end Body_Of_Hyper_shift;

   function Parse_Hyper_shift (P : in out Parser) return Hyper_shift_Type is
   begin
      Enter (P, 6);
      declare
         R : constant Hyper_shift_Type := Body_Of_Hyper_shift (P);
      begin
         P.Depth := P.Depth - 1;
         return R;
      end;
   end Parse_Hyper_shift;

   function Body_Of_Hyper_tail (P : in out Parser) return Hyper_tail_Type is
   R : Hyper_tail_Type;
   begin
      Skip_Ws (P);
      R.Hyper_name := Parse_Hyper_name (P); if P.Failed then return R; end if;
      Skip_Ws (P);
      declare
         N : constant Natural := Scan_Hyper_COLON (P.Text.all, P.Pos, Limit (P));
      begin
         if N = 0 then Fail (P, "COLON"); return R; end if;
         R.Hyper_COLON := To_Unbounded_String (P.Text (P.Pos .. P.Pos + N - 1)); P.Pos := P.Pos + N;
      end;
      Skip_Ws (P);
      declare
         N : constant Natural := Scan_Hyper_value (P.Text.all, P.Pos, Limit (P));
      begin
         R.Hyper_value := To_Unbounded_String (P.Text (P.Pos .. P.Pos + N - 1)); P.Pos := P.Pos + N;
      end;
      return R;
   end Body_Of_Hyper_tail;

   function Parse_Hyper_tail (P : in out Parser) return Hyper_tail_Type is
   begin
      Enter (P, 7);
      declare
         R : constant Hyper_tail_Type := Body_Of_Hyper_tail (P);
      begin
         P.Depth := P.Depth - 1;
         return R;
      end;
   end Parse_Hyper_tail;

   function Body_Of_Hyper_value (P : in out Parser) return Hyper_value_Type is
   R : Hyper_value_Type;
   Save : Natural;
   begin
      declare
         N : constant Natural := Scan_Hyper_value (P.Text.all, P.Pos, Limit (P));
      begin
         R := To_Unbounded_String (P.Text (P.Pos .. P.Pos + N - 1));
         P.Pos := P.Pos + N;
         return R;
      end;
   end Body_Of_Hyper_value;

   function Parse_Hyper_value (P : in out Parser) return Hyper_value_Type is
   begin
      Enter (P, 8);
      declare
         R : constant Hyper_value_Type := Body_Of_Hyper_value (P);
      begin
         P.Depth := P.Depth - 1;
         return R;
      end;
   end Parse_Hyper_value;

   function Body_Of_Hyper_line_end (P : in out Parser) return Hyper_line_end_Type is
   R : Hyper_line_end_Type;
   begin
      declare
         N : constant Natural := Scan_Hyper_line_end (P.Text.all, P.Pos, Limit (P));
      begin
         if N = 0 then Fail (P, "line_end"); return R; end if;
         R := To_Unbounded_String (P.Text (P.Pos .. P.Pos + N - 1));
         P.Pos := P.Pos + N;
         return R;
      end;
   end Body_Of_Hyper_line_end;

   function Parse_Hyper_line_end (P : in out Parser) return Hyper_line_end_Type is
   begin
      Enter (P, 9);
      declare
         R : constant Hyper_line_end_Type := Body_Of_Hyper_line_end (P);
      begin
         P.Depth := P.Depth - 1;
         return R;
      end;
   end Parse_Hyper_line_end;

   function Body_Of_Hyper_name (P : in out Parser) return Hyper_name_Type is
   R : Hyper_name_Type;
   begin
      if P.Pos > Limit (P) then Fail (P, "a Hyper_name_Type"); return R; end if;
      if P.Pos + 5 - 1 <= Limit (P) and then P.Text (P.Pos .. P.Pos + 5 - 1) = "label" then
         R := Hyper_name_Label; P.Pos := P.Pos + 5;
      elsif P.Pos + 6 - 1 <= Limit (P) and then P.Text (P.Pos .. P.Pos + 6 - 1) = "number" then
         R := Hyper_name_Number; P.Pos := P.Pos + 6;
      elsif P.Pos + 5 - 1 <= Limit (P) and then P.Text (P.Pos .. P.Pos + 5 - 1) = "count" then
         R := Hyper_name_Count; P.Pos := P.Pos + 5;
      elsif P.Pos + 7 - 1 <= Limit (P) and then P.Text (P.Pos .. P.Pos + 7 - 1) = "default" then
         R := Hyper_name_Default; P.Pos := P.Pos + 7;
      elsif P.Pos + 4 - 1 <= Limit (P) and then P.Text (P.Pos .. P.Pos + 4 - 1) = "none" then
         R := Hyper_name_None; P.Pos := P.Pos + 4;
      elsif P.Pos + 4 - 1 <= Limit (P) and then P.Text (P.Pos .. P.Pos + 4 - 1) = "root" then
         R := Hyper_name_Root; P.Pos := P.Pos + 4;
      elsif P.Pos + 6 - 1 <= Limit (P) and then P.Text (P.Pos .. P.Pos + 6 - 1) = "prefix" then
         R := Hyper_name_Hyper_prefix; P.Pos := P.Pos + 6;
      elsif P.Pos + 6 - 1 <= Limit (P) and then P.Text (P.Pos .. P.Pos + 6 - 1) = "format" then
         R := Hyper_name_Format; P.Pos := P.Pos + 6;
      elsif P.Pos + 7 - 1 <= Limit (P) and then P.Text (P.Pos .. P.Pos + 7 - 1) = "heading" then
         R := Hyper_name_Heading; P.Pos := P.Pos + 7;
      else Fail (P, "`label` or `number` or `count` or `default` or `none` or `root` or `prefix` or `format` or `heading`"); end if;
      return R;
   end Body_Of_Hyper_name;

   function Parse_Hyper_name (P : in out Parser) return Hyper_name_Type is
   begin
      Enter (P, 10);
      declare
         R : constant Hyper_name_Type := Body_Of_Hyper_name (P);
      begin
         P.Depth := P.Depth - 1;
         return R;
      end;
   end Parse_Hyper_name;

   function Body_Of_Hyper_prefix (P : in out Parser) return Hyper_prefix_Type is
   R : Hyper_prefix_Type;
   begin
      declare
         N : constant Natural := Scan_Hyper_prefix (P.Text.all, P.Pos, Limit (P));
      begin
         if N = 0 then Fail (P, "prefix"); return R; end if;
         R := To_Unbounded_String (P.Text (P.Pos .. P.Pos + N - 1));
         P.Pos := P.Pos + N;
         return R;
      end;
   end Body_Of_Hyper_prefix;

   function Parse_Hyper_prefix (P : in out Parser) return Hyper_prefix_Type is
   begin
      Enter (P, 11);
      declare
         R : constant Hyper_prefix_Type := Body_Of_Hyper_prefix (P);
      begin
         P.Depth := P.Depth - 1;
         return R;
      end;
   end Parse_Hyper_prefix;

   function Body_Of_Hyper_uuid (P : in out Parser) return Hyper_uuid_Type is
   R : Hyper_uuid_Type;
   begin
      declare
         N : constant Natural := Scan_Hyper_uuid (P.Text.all, P.Pos, Limit (P));
      begin
         if N = 0 then Fail (P, "uuid"); return R; end if;
         R := To_Unbounded_String (P.Text (P.Pos .. P.Pos + N - 1));
         P.Pos := P.Pos + N;
         return R;
      end;
   end Body_Of_Hyper_uuid;

   function Parse_Hyper_uuid (P : in out Parser) return Hyper_uuid_Type is
   begin
      Enter (P, 15);
      declare
         R : constant Hyper_uuid_Type := Body_Of_Hyper_uuid (P);
      begin
         P.Depth := P.Depth - 1;
         return R;
      end;
   end Parse_Hyper_uuid;

   function Body_Of_Hyper_COLON (P : in out Parser) return Hyper_COLON_Type is
   R : Hyper_COLON_Type;
   begin
      declare
         N : constant Natural := Scan_Hyper_COLON (P.Text.all, P.Pos, Limit (P));
      begin
         if N = 0 then Fail (P, "COLON"); return R; end if;
         R := To_Unbounded_String (P.Text (P.Pos .. P.Pos + N - 1));
         P.Pos := P.Pos + N;
         return R;
      end;
   end Body_Of_Hyper_COLON;

   function Parse_Hyper_COLON (P : in out Parser) return Hyper_COLON_Type is
   begin
      Enter (P, 28);
      declare
         R : constant Hyper_COLON_Type := Body_Of_Hyper_COLON (P);
      begin
         P.Depth := P.Depth - 1;
         return R;
      end;
   end Parse_Hyper_COLON;

   function Body_Of_Word (P : in out Parser) return Word_Type is
   R : Word_Type;
   begin
      declare
         N : constant Natural := Scan_Word (P.Text.all, P.Pos, Limit (P));
      begin
         if N = 0 then Fail (P, "a word"); return R; end if;
         R := To_Unbounded_String (P.Text (P.Pos .. P.Pos + N - 1));
         P.Pos := P.Pos + N;
         return R;
      end;
   end Body_Of_Word;

   function Parse_Word (P : in out Parser) return Word_Type is
   begin
      Enter (P, 29);
      declare
         R : constant Word_Type := Body_Of_Word (P);
      begin
         P.Depth := P.Depth - 1;
         return R;
      end;
   end Parse_Word;

   function Body_Of_Int (P : in out Parser) return Int_Type is
   R : Int_Type;
   begin
      declare
         N : constant Natural := Scan_Int (P.Text.all, P.Pos, Limit (P));
      begin
         if N = 0 then Fail (P, "a int"); return R; end if;
         R := To_Unbounded_String (P.Text (P.Pos .. P.Pos + N - 1));
         P.Pos := P.Pos + N;
         return R;
      end;
   end Body_Of_Int;

   function Parse_Int (P : in out Parser) return Int_Type is
   begin
      Enter (P, 30);
      declare
         R : constant Int_Type := Body_Of_Int (P);
      begin
         P.Depth := P.Depth - 1;
         return R;
      end;
   end Parse_Int;

   function Body_Of_Str (P : in out Parser) return Str_Type is
   R : Str_Type;
   begin
      declare
         N : constant Natural := Scan_Str (P.Text.all, P.Pos, Limit (P));
      begin
         if N = 0 then Fail (P, "a str"); return R; end if;
         R := To_Unbounded_String (P.Text (P.Pos .. P.Pos + N - 1));
         P.Pos := P.Pos + N;
         return R;
      end;
   end Body_Of_Str;

   function Parse_Str (P : in out Parser) return Str_Type is
   begin
      Enter (P, 31);
      declare
         R : constant Str_Type := Body_Of_Str (P);
      begin
         P.Depth := P.Depth - 1;
         return R;
      end;
   end Parse_Str;

   function Body_Of_Hyper_line_1 (P : in out Parser) return Hyper_line_1_Type is
   R : Hyper_line_1_Type;
   Save : Natural;
   begin
      loop
         exit when Natural (R.Length) >= 1;
         declare
            Start : constant Natural := P.Pos;
         begin
            Skip_Ws (P);
            if P.Pos > Limit (P) then P.Pos := Start; exit; end if;
            declare V : Hyper_entry_Type := Parse_Hyper_entry (P); begin if P.Failed then P.Failed := False; P.Pos := Start; exit; end if; R.Append (new Hyper_entry_Type'(V)); end;
         end;
      end loop;
      return R;
   end Body_Of_Hyper_line_1;

   function Parse_Hyper_line_1 (P : in out Parser) return Hyper_line_1_Type is
   begin
      Enter (P, 32);
      declare
         R : constant Hyper_line_1_Type := Body_Of_Hyper_line_1 (P);
      begin
         P.Depth := P.Depth - 1;
         return R;
      end;
   end Parse_Hyper_line_1;

   function Body_Of_Hyper_content_1 (P : in out Parser) return Hyper_content_1_Type is
   R : Hyper_content_1_Type;
   Save : Natural;
   begin
      declare
         N : constant Natural := Scan_Hyper_content_1 (P.Text.all, P.Pos, Limit (P));
      begin
         R := To_Unbounded_String (P.Text (P.Pos .. P.Pos + N - 1));
         P.Pos := P.Pos + N;
         return R;
      end;
   end Body_Of_Hyper_content_1;

   function Parse_Hyper_content_1 (P : in out Parser) return Hyper_content_1_Type is
   begin
      Enter (P, 33);
      declare
         R : constant Hyper_content_1_Type := Body_Of_Hyper_content_1 (P);
      begin
         P.Depth := P.Depth - 1;
         return R;
      end;
   end Parse_Hyper_content_1;

   function Body_Of_Hyper_content_2 (P : in out Parser) return Hyper_content_2_Type is
   R : Hyper_content_2_Type;
   Save : Natural;
   begin
      declare
         N : constant Natural := Scan_Hyper_content_2 (P.Text.all, P.Pos, Limit (P));
      begin
         R := To_Unbounded_String (P.Text (P.Pos .. P.Pos + N - 1));
         P.Pos := P.Pos + N;
         return R;
      end;
   end Body_Of_Hyper_content_2;

   function Parse_Hyper_content_2 (P : in out Parser) return Hyper_content_2_Type is
   begin
      Enter (P, 34);
      declare
         R : constant Hyper_content_2_Type := Body_Of_Hyper_content_2 (P);
      begin
         P.Depth := P.Depth - 1;
         return R;
      end;
   end Parse_Hyper_content_2;

   function Body_Of_Hyper_directive_1 (P : in out Parser) return Hyper_directive_1_Type is
   R : Hyper_directive_1_Type;
   Save : Natural;
   begin
      declare
         N : constant Natural := Scan_Hyper_directive_1 (P.Text.all, P.Pos, Limit (P));
      begin
         R := To_Unbounded_String (P.Text (P.Pos .. P.Pos + N - 1));
         P.Pos := P.Pos + N;
         return R;
      end;
   end Body_Of_Hyper_directive_1;

   function Parse_Hyper_directive_1 (P : in out Parser) return Hyper_directive_1_Type is
   begin
      Enter (P, 35);
      declare
         R : constant Hyper_directive_1_Type := Body_Of_Hyper_directive_1 (P);
      begin
         P.Depth := P.Depth - 1;
         return R;
      end;
   end Parse_Hyper_directive_1;

   function Rule_Name (I : Natural) return String is
     (case I is
        when 1 => "outline",
        when 2 => "line",
        when 3 => "entry",
        when 4 => "content",
        when 5 => "directive",
        when 6 => "shift",
        when 7 => "tail",
        when 8 => "value",
        when 9 => "line_end",
        when 10 => "name",
        when 11 => "prefix",
        when 12 => "depth",
        when 13 => "shift_dir",
        when 14 => "shift_more",
        when 15 => "uuid",
        when 16 => "slug_char",
        when 17 => "title",
        when 18 => "title_start",
        when 19 => "title_char",
        when 20 => "ws",
        when 21 => "comment",
        when 22 => "comment_char",
        when 23 => "DIGIT",
        when 24 => "LF",
        when 25 => "CR",
        when 26 => "SP",
        when 27 => "HTAB",
        when 28 => "COLON",
        when 29 => "word",
        when 30 => "int",
        when 31 => "str",
        when 32 => "",
        when 33 => "",
        when 34 => "",
        when 35 => "",
        when others => "");
   
   function Render (P : Parser) return String is
      At_Pos : constant Natural := P.Err_Pos;
      Last   : constant Natural := P.Text'Last;
      At_End : constant Boolean := At_Pos > Last;
      Line   : Natural := 1;
      Col    : Natural := 1;
      Start  : Natural := 1;
      Msg    : Unbounded_String;
   
      function Img (N : Natural) return String is
         S : constant String := Natural'Image (N);
      begin
         return S (S'First + 1 .. S'Last);
      end Img;
   begin
      for I in 1 .. Natural'Min (At_Pos, Last + 1) - 1 loop
         if P.Text (I) = ASCII.LF then
            Line := Line + 1;
            Col := 1;
            Start := I + 1;
         else
            Col := Col + 1;
         end if;
      end loop;
      Append (Msg, Img (Line) & ":" & Img (Col) & ":" & Img (At_Pos - 1) & ": expected ");
      if P.Alt_N > 1 then
         Append (Msg, "one of ");
      end if;
      for I in 1 .. P.Alt_N loop
         if I > 1 then
            Append (Msg, ", ");
         end if;
         Append (Msg, P.Alts (I));
      end loop;
      if P.More then
         Append (Msg, ", ...");
      end if;
      Append (Msg, ", found " & Found (P, At_Pos));
      declare
         Stop : Natural := Start;
      begin
         while Stop <= Last and then P.Text (Stop) /= ASCII.LF loop
            Stop := Stop + 1;
         end loop;
         declare
            W   : constant Natural := Col - 1;
            Pad : constant String :=
              (if W <= Spaces'Length then Spaces (1 .. W) else Spaces);
         begin
            Append (Msg, ASCII.LF & "  " & P.Text (Start .. Stop - 1)
              & ASCII.LF & "  " & Pad & "^");
         end;
      end;
      for K in reverse 1 .. P.Err_Depth loop
         declare
            Nm : constant String := Rule_Name (P.Err_Stk (K));
            Sp : Natural := P.Err_Stkpos (K);
            L  : Natural := 1;
            Ls : Natural := 1;
            Le : Natural;
         begin
            if Nm'Length > 0 then
               while Sp <= Last and then P.Text (Sp) in ' ' | ASCII.HT | ASCII.LF | ASCII.CR loop
                  Sp := Sp + 1;
               end loop;
               for I in 1 .. Natural'Min (Sp, Last + 1) - 1 loop
                  if P.Text (I) = ASCII.LF then
                     L := L + 1;
                     Ls := I + 1;
                  end if;
               end loop;
               if L + (if At_End then 1 else 3) <= Line then
                  Le := Ls;
                  while Le <= Last and then P.Text (Le) /= ASCII.LF loop
                     Le := Le + 1;
                  end loop;
                  Append (Msg, ASCII.LF & "  " & Img (L) & ":" & Img (Sp - Ls + 1)
                    & ":" & Img (Sp - 1) & ": "
                    & (if At_End then "the " else "inside the ") & Nm
                    & " that begins here" & (if At_End then " is not finished:" else ":")
                    & ASCII.LF & "  " & P.Text (Ls .. Le - 1) & ASCII.LF & "  "
                    & (if Sp - Ls <= Spaces'Length then Spaces (1 .. Sp - Ls) else Spaces)
                    & "^");
                  exit;
               end if;
            end if;
         end;
      end loop;
      return To_String (Msg);
   end Render;
   
   function Parse_Text (Text : String) return Hyper_outline_Type is
      --  A 1-based copy: positions are indexes into it, wherever the
      --  caller's string starts.
      function Rebase (S : String) return String is
         R : String (1 .. S'Length);
      begin
         R := S;
         return R;
      end Rebase;

      T : aliased constant String := Rebase (Text);
      P : Parser := (Text => T'Unchecked_Access, Pos => 1, Last => Natural'Last, others => <>);
      R : Hyper_outline_Type;
   begin
      begin
      Skip_Ws (P);
         R := Parse_Hyper_outline (P);
         if P.Failed then
            raise Parse_Error with Render (P);
         end if;
      Skip_Ws (P);
         if P.Pos <= T'Last then
            Fail (P, "end of config");
            raise Parse_Error with Render (P);
         end if;
      end;
      return R;
   end Parse_Text;

end Outline_Grammar.Parser;

