--  set_templates.ads — the default templates of the title page of a set, copies of template/set.typ and
--  template/set.html.typ (tests/features.sh checks that `buildabook set --print-template` equals the file).
package Set_Templates is
   function Pdf_Template return String;
   function Html_Template return String;
end Set_Templates;
