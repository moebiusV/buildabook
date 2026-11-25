package body Set_Templates is

   function Pdf_Template return String is
   begin
      return
        "// buildabook: the default template of the title page of a set of volumes." & ASCII.LF &
        "//" & ASCII.LF &
        "// buildabook writes these bindings above this file and compiles the result:" & ASCII.LF &
        "//   set-title  set-subtitle  set-author  set-year      strings from the `set` block of book.conf" & ASCII.LF &
        "//   set-contents                                       ""volumes"" or ""chapters""" & ASCII.LF &
        "//   set-volumes   an array, one dictionary per volume: (number, label, title, pdf, chapters: ((name, title), ...))" & ASCII.LF &
        "// A book may replace this file: `template` in the `set` block of book.conf (or book.set.typ beside book.conf)." & ASCII.LF &
        "#set document(title: set-title, author: set-author)" & ASCII.LF &
        "#set page(width: 6in, height: 9in, margin: (x: 0.9in, y: 1in), numbering: none)" & ASCII.LF &
        "#set text(size: 11pt, lang: ""en"")" & ASCII.LF &
        "#set par(justify: false)" & ASCII.LF &
        "" & ASCII.LF &
        "#align(center)[" & ASCII.LF &
        "  #v(1.2in)" & ASCII.LF &
        "  #text(size: 28pt, weight: ""bold"")[#set-title]" & ASCII.LF &
        "  #if set-subtitle != """" [" & ASCII.LF &
        "    #v(0.6em)" & ASCII.LF &
        "    #text(size: 14pt, style: ""italic"")[#set-subtitle]" & ASCII.LF &
        "  ]" & ASCII.LF &
        "  #v(1.5em)" & ASCII.LF &
        "  #text(size: 14pt)[#set-author]" & ASCII.LF &
        "  #if set-year != """" [" & ASCII.LF &
        "    #v(0.4em)" & ASCII.LF &
        "    #set-year" & ASCII.LF &
        "  ]" & ASCII.LF &
        "]" & ASCII.LF &
        "#pagebreak()" & ASCII.LF &
        "" & ASCII.LF &
        "#heading(level: 1, outlined: false)[Contents]" & ASCII.LF &
        "#for vol in set-volumes [" & ASCII.LF &
        "  #v(0.9em)" & ASCII.LF &
        "  #text(weight: ""bold"")[#vol.label --- #vol.title]" & ASCII.LF &
        "  #if set-contents == ""chapters"" [" & ASCII.LF &
        "    #for c in vol.chapters [" & ASCII.LF &
        "      #h(1.2em) #c.at(0) --- #c.at(1) \" & ASCII.LF &
        "    ]" & ASCII.LF &
        "  ]" & ASCII.LF &
        "]" & ASCII.LF;
   end Pdf_Template;

   function Html_Template return String is
   begin
      return
        "// buildabook: the default HTML template of the title page of a set of volumes (see set.typ for the bindings)." & ASCII.LF &
        "// Needs `typst compile --features html --format html`." & ASCII.LF &
        "#set document(title: set-title, author: set-author)" & ASCII.LF &
        "" & ASCII.LF &
        "#html.elem(""h1"")[#set-title]" & ASCII.LF &
        "#if set-subtitle != """" [ #html.elem(""p"")[#html.elem(""em"")[#set-subtitle]] ]" & ASCII.LF &
        "#html.elem(""p"")[#set-author #if set-year != """" [ (#set-year)]]" & ASCII.LF &
        "#html.elem(""h2"")[Contents]" & ASCII.LF &
        "#html.elem(""ul"")[" & ASCII.LF &
        "  #for vol in set-volumes [" & ASCII.LF &
        "    #html.elem(""li"")[" & ASCII.LF &
        "      #html.elem(""strong"")[#vol.label --- #vol.title]" & ASCII.LF &
        "      #if set-contents == ""chapters"" [" & ASCII.LF &
        "        #html.elem(""ul"")[" & ASCII.LF &
        "          #for c in vol.chapters [ #html.elem(""li"")[#c.at(0) --- #c.at(1)] ]" & ASCII.LF &
        "        ]" & ASCII.LF &
        "      ]" & ASCII.LF &
        "    ]" & ASCII.LF &
        "  ]" & ASCII.LF &
        "]" & ASCII.LF;
   end Html_Template;

end Set_Templates;
