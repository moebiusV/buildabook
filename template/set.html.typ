// buildabook: the default HTML template of the title page of a set of volumes (see set.typ for the bindings).
// Needs `typst compile --features html --format html`.
#set document(title: set-title, author: set-author)

#html.elem("h1")[#set-title]
#if set-subtitle != "" [ #html.elem("p")[#html.elem("em")[#set-subtitle]] ]
#html.elem("p")[#set-author #if set-year != "" [ (#set-year)]]
#html.elem("h2")[Contents]
#html.elem("ul")[
  #for vol in set-volumes [
    #html.elem("li")[
      #html.elem("strong")[#vol.label --- #vol.title]
      #if set-contents == "chapters" [
        #html.elem("ul")[
          #for c in vol.chapters [ #html.elem("li")[#c.at(0) --- #c.at(1)] ]
        ]
      ]
    ]
  ]
]
