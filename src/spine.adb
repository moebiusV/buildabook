--  spine.adb — read the page count, compute the spine, rewrite cover.typ.

with Ada.Directories;
with Ada.Strings.Fixed;

with Files;
with Shell;

package body Spine is

   --  Extract the "Pages:" value from pdfinfo output; 0 if not found.
   function Parse_Pages (Info : String) return Natural is
      P : Natural := Ada.Strings.Fixed.Index (Info, "Pages:");
      N : Natural := 0;
   begin
      if P = 0 then
         return 0;
      end if;
      P := P + 6;   -- past "Pages:"
      while P <= Info'Last
        and then (Info (P) = ' ' or else Info (P) = ASCII.HT)
      loop
         P := P + 1;
      end loop;
      while P <= Info'Last and then Info (P) in '0' .. '9' loop
         N := N * 10 + (Character'Pos (Info (P)) - Character'Pos ('0'));
         P := P + 1;
      end loop;
      return N;
   end Parse_Pages;

   --  N with Places decimals, e.g. Format (1.3125, 3) = "1.313".
   function Format (N : Long_Float; Places : Positive) return String is
      Scale : constant Natural := 10 ** Places;
      V     : constant Natural := Natural (Long_Float'Rounding (N * Long_Float (Scale)));
      Frac  : constant String := Ada.Strings.Fixed.Trim (Natural'Image (Scale + V mod Scale), Ada.Strings.Left);
   begin
      return Ada.Strings.Fixed.Trim (Natural'Image (V / Scale), Ada.Strings.Left)
        & "." & Frac (Frac'First + 1 .. Frac'Last);
   end Format;

   --  A length "0.89", "0.89in" or "22mm", in inches.  Unit is used when S has none.
   function Length_Of (S : String; Unit : String := "in") return Long_Float is
      Last : Natural := S'Last;
      U    : String (1 .. 2) := "in";
   begin
      if Unit = "mm" then
         U := "mm";
      end if;
      if S'Length > 2 and then S (S'Last - 1 .. S'Last) in "in" | "mm" then
         U := S (S'Last - 1 .. S'Last);
         Last := S'Last - 2;
      end if;
      for Ch of S (S'First .. Last) loop
         if Ch not in '0' .. '9' | '.' then
            raise Spine_Error with "not a length: '" & S & "' (write 0.89in or 22mm)";
         end if;
      end loop;
      declare
         T : constant String := S (S'First .. Last);
         V : constant Long_Float :=
           Long_Float'Value (if Ada.Strings.Fixed.Index (T, ".") = 0 then T & ".0" else T);
      begin
         return (if U = "mm" then V / 25.4 else V);
      end;
   exception
      when Constraint_Error =>
         raise Spine_Error with "not a length: '" & S & "' (write 0.89in or 22mm)";
   end Length_Of;

   procedure Parse_Size (S : String; Width, Height : out Long_Float) is
      X : constant Natural := Ada.Strings.Fixed.Index (S, "x");
   begin
      if X <= S'First or else X = S'Last then
         raise Spine_Error with "not a size: '" & S & "' (write 6x9 or 148x210mm)";
      end if;
      declare
         Unit : constant String := (if S'Length > 2 and then S (S'Last - 1 .. S'Last) = "mm" then "mm" else "in");
      begin
         Width := Length_Of (S (S'First .. X - 1), Unit);
         Height := Length_Of (S (X + 1 .. S'Last), Unit);
      end;
   end Parse_Size;

   --  Lulu's hardcover spine, from the table in its Book Creation Guide: the
   --  width in inches up to each page count.
   type Step is record
      Upto  : Positive;
      Width : Long_Float;
   end record;
   Lulu_Case : constant array (Positive range <>) of Step :=
     [(84, 0.25), (140, 0.5), (168, 0.625), (194, 0.688), (222, 0.75), (250, 0.813), (278, 0.875),
      (306, 0.938), (334, 1.0), (360, 1.063), (388, 1.125), (416, 1.188), (444, 1.25), (472, 1.313),
      (500, 1.375), (528, 1.438), (556, 1.5), (582, 1.563), (610, 1.625), (638, 1.688), (666, 1.75),
      (694, 1.813), (722, 1.875), (750, 1.938), (778, 2.0), (799, 2.063), (800, 2.125)];

   function Compute (Pages : Positive; Spec : Print_Spec) return Geometry is
      function Or_Else (U : Unbounded_String; Default : String) return String is
        (if Length (U) = 0 then Default else To_String (U));

      Printer : constant String := To_String (Spec.Printer);
      Binding : constant String := Or_Else (Spec.Binding, "paperback");
      Paper_S : constant String := To_String (Spec.Paper);
      --  the older paper names of KDP's colour books are inks
      Old_Ink : constant Boolean := Paper_S in "standard-color" | "premium-color";
      Paper   : constant String := (if Paper_S = "" or else Old_Ink then "cream" else Paper_S);
      Ink     : constant String :=
        (if Old_Ink then (if Paper_S = "premium-color" then "premium-color" else "color")
         else Or_Else (Spec.Ink, "bw"));
      Colour  : constant Boolean := Ink in "color" | "premium-color";
      Finish  : constant String := To_String (Spec.Finish);
      N       : constant Long_Float := Long_Float (Pages);
      Name    : constant String := (if Printer = "" then "no printer" else "printer " & Printer);

      G      : Geometry := (Tw => 0.0, Th => 0.0, Bd => -1.0, Sw => -1.0, Fl => 0.0);
      W, H   : Long_Float;
      White  : Boolean := Paper = "white";

      --  KDP: inches of spine for each page
      function Kdp_Page return Long_Float is
      begin
         if Colour then
            if Paper_S = "cream" then
               raise Spine_Error with "kdp prints colour on white paper only";
            end if;
            return (if Ink = "premium-color" then 0.002347 else 0.002252);
         elsif Ink = "premium-bw" then
            raise Spine_Error with "kdp has no premium-bw ink (bw, color or premium-color)";
         end if;
         return (if White then 0.002252 else 0.0025);
      end Kdp_Page;

      function Lulu_Case_Spine return Long_Float is
      begin
         if Pages < 24 or else Pages > 800 then
            raise Spine_Error with "lulu binds a hardcover of 24 to 800 pages";
         end if;
         for S of Lulu_Case loop
            if Pages <= S.Upto then
               return S.Width;
            end if;
         end loop;
         return 2.125;
      end Lulu_Case_Spine;
   begin
      if Printer not in "" | "lulu" | "kdp" | "rapido" | "sureprint" then
         raise Spine_Error with "unknown printer '" & Printer & "' (lulu, kdp, rapido, sureprint)";
      elsif Binding not in "paperback" | "hardcover" | "dust-jacket" then
         raise Spine_Error with "unknown binding '" & Binding & "' (paperback, hardcover, dust-jacket)";
      elsif Paper not in "cream" | "white" then
         raise Spine_Error with "unknown paper '" & Paper & "' (cream, white)";
      elsif Ink not in "bw" | "premium-bw" | "color" | "premium-color" then
         raise Spine_Error with "unknown ink '" & Ink & "' (bw, premium-bw, color, premium-color)";
      elsif Finish not in "" | "matte" | "gloss" then
         raise Spine_Error with "unknown finish '" & Finish & "' (matte, gloss)";
      end if;
      Parse_Size (Or_Else (Spec.Trim, "6x9"), W, H);
      if Printer = "kdp" and then Colour then
         White := True;
      end if;

      if Binding = "paperback" then
         G.Tw := W;
         G.Th := H;
         G.Bd := 0.125;
         if Printer = "" then
            if Paper = "cream" then
               G.Sw := N / 399.0;
            end if;
         elsif Printer = "lulu" then
            G.Sw := N / 444.0 + 0.06;
         elsif Printer = "kdp" then
            G.Sw := N * Kdp_Page;
         elsif Printer = "rapido" then
            G.Sw := N * (if White then 0.002289 else 0.002167) + 0.025;
         else
            G.Sw := (Long_Float ((Pages + 1) / 2) * 0.108 + 0.87) / 25.4;
         end if;
      elsif Binding = "hardcover" then
         if Printer = "lulu" then
            G.Tw := W + 0.25;
            G.Th := H + 0.5;
            G.Bd := 0.625;
            G.Sw := Lulu_Case_Spine;
         elsif Printer = "kdp" then
            if Pages < 75 or else Pages > 550 then
               raise Spine_Error with "kdp binds a hardcover of 75 to 550 pages";
            end if;
            if not ((abs (W - 5.5) < 0.001 and then abs (H - 8.5) < 0.001)
                    or else (abs (W - 6.0) < 0.001 and then abs (H - 9.0) < 0.001)
                    or else (abs (W - 6.14) < 0.001 and then abs (H - 9.21) < 0.001)
                    or else (abs (W - 7.0) < 0.001 and then abs (H - 10.0) < 0.001)
                    or else (abs (W - 8.25) < 0.001 and then abs (H - 11.0) < 0.001))
            then
               raise Spine_Error with "kdp hardcover trims are 5.5x8.5, 6x9, 6.14x9.21, 7x10 and 8.25x11";
            end if;
            G.Tw := W + 0.197;
            G.Th := H + 0.236;
            G.Bd := 0.591;
            G.Sw := N * Kdp_Page + 0.189;
         elsif Printer = "sureprint" then
            G.Sw := (Long_Float ((Pages + 1) / 2) * 0.108 + 5.0) / 25.4;
         end if;
      elsif Printer = "lulu" then   --  dust jacket
         G.Tw := W + 0.25;
         G.Th := H + 0.25;
         G.Bd := 0.25;
         G.Fl := 3.375;
         G.Sw := Lulu_Case_Spine;
      end if;

      --  the figures given in book.conf come first; what nobody gave is an error, never a guess
      if Length (Spec.Panel) > 0 then
         Parse_Size (To_String (Spec.Panel), G.Tw, G.Th);
      end if;
      if Binding = "hardcover" and then Length (Spec.Wrap) > 0 then
         G.Bd := Length_Of (To_String (Spec.Wrap));
      elsif Binding /= "hardcover" and then Length (Spec.Bleed) > 0 then
         G.Bd := Length_Of (To_String (Spec.Bleed));
      end if;
      if Length (Spec.Spine) > 0 then
         G.Sw := Length_Of (To_String (Spec.Spine));
      end if;
      if Binding = "dust-jacket" and then Length (Spec.Flap) > 0 then
         G.Fl := Length_Of (To_String (Spec.Flap));
      end if;

      declare
         Need : Unbounded_String;
         procedure Want (Missing : Boolean; Key : String) is
         begin
            if Missing then
               Append (Need, (if Length (Need) > 0 then ", " else "") & "`" & Key & "`");
            end if;
         end Want;
      begin
         Want (G.Tw <= 0.0, "panel");
         Want (G.Bd < 0.0, (if Binding = "hardcover" then "wrap" else "bleed"));
         Want (G.Sw < 0.0, "spine");
         Want (Binding = "dust-jacket" and then G.Fl <= 0.0, "flap");
         if Length (Need) > 0 then
            raise Spine_Error with
              "no published figures here for " & Name & ", " & Binding & ", " & Paper & " paper: set "
              & To_String (Need) & " in the print block, from the printer's template";
         end if;
      end;
      return G;
   end Compute;

   --  Replace the line "#let Name = ..." in Text with New_Line; Found = whether
   --  it was present.  Preserves every other byte (LF-separated lines).
   function Rewrite
     (Text : String; Name : String; New_Line : String; Found : out Boolean) return String
   is
      Key   : constant String := "#let " & Name & " =";
      Acc   : Unbounded_String;
      Start : Natural := Text'First;
      I     : Natural;
   begin
      Found := False;
      loop
         I := Ada.Strings.Fixed.Index
           (Text (Start .. Text'Last), String'(1 => ASCII.LF));
         declare
            Line : constant String :=
              (if I = 0 then Text (Start .. Text'Last)
               else Text (Start .. I - 1));
         begin
            if Line'Length >= Key'Length
              and then Line (Line'First .. Line'First + Key'Length - 1) = Key
            then
               Append (Acc, New_Line);
               Found := True;
            else
               Append (Acc, Line);
            end if;
            exit when I = 0;
            Append (Acc, ASCII.LF);
            Start := I + 1;
         end;
      end loop;
      return To_String (Acc);
   end Rewrite;

   function Update
     (Pdf_Path   : String;
      Cover_Path : String;
      Spec       : Print_Spec) return Boolean
   is
      Pages : Natural;
   begin
      if not Ada.Directories.Exists (Pdf_Path) then
         raise Spine_Error with
           "missing " & Pdf_Path & " (needed to compute the cover spine)";
      end if;
      if not Ada.Directories.Exists (Cover_Path) then
         raise Spine_Error with
           "missing " & Cover_Path & " (needed to build the cover)";
      end if;

      Pages := Parse_Pages (Shell.Capture ("pdfinfo " & Pdf_Path));
      if Pages = 0 then
         raise Spine_Error with
           "could not determine the page count of " & Pdf_Path &
           " (pdfinfo missing or failed — needs poppler-utils)";
      end if;

      declare
         G       : constant Geometry := Compute (Pages, Spec);
         Printer : constant String := To_String (Spec.Printer);
         Binding : constant String := To_String (Spec.Binding);
         Paper   : constant String := (if Length (Spec.Paper) = 0 then "cream" else To_String (Spec.Paper));
         Count   : constant String := Ada.Strings.Fixed.Trim (Natural'Image (Pages), Ada.Strings.Left);
         What    : constant String :=
           (if Printer = "" and then Binding in "" | "paperback" then "50# cream"
            else (if Printer = "" then "" else Printer & ", ")
                 & (if Binding in "" | "paperback" then "" else Binding & ", ") & Paper);
         Text    : Unbounded_String := To_Unbounded_String (Files.Read (Cover_Path));
         Found   : Boolean;

         procedure Set (Name, Value, Comment : String; Required : Boolean) is
         begin
            Text := To_Unbounded_String
              (Rewrite (To_String (Text), Name,
                        "#let " & Name & " = " & Value & "in   // " & Comment, Found));
            if Required and then not Found then
               raise Spine_Error with
                 Cover_Path & " has no `#let " & Name & " =` line, which these print settings need";
            end if;
         end Set;
      begin
         Set ("sw", Format (G.Sw, (if Binding in "" | "paperback" then 2 else 3)),
              "spine width (" & Count & " pp, " & What & ")", False);
         if not Found then
            return False;
         end if;
         if Spec.Full then
            Set ("tw", Format (G.Tw, 3), "panel width", True);
            Set ("th", Format (G.Th, 3), "panel height", True);
            Set ("bd", Format (G.Bd, 3), (if Binding = "hardcover" then "wrap" else "bleed"), True);
            Set ("fl", Format (G.Fl, 3), "jacket flap", G.Fl > 0.0);
         end if;
         Files.Write (Cover_Path, To_String (Text));
         return True;
      end;
   end Update;

end Spine;
