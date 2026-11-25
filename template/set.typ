// buildabook: the default template of the title page of a set of volumes.
//
// buildabook writes these bindings above this file and compiles the result:
//   set-title  set-subtitle  set-author  set-year      strings from the `set` block of book.conf
//   set-contents                                       "volumes" or "chapters"
//   set-volumes   an array, one dictionary per volume: (number, label, title, pdf, chapters: ((name, title), ...))
// A book may replace this file: `template` in the `set` block of book.conf (or book.set.typ beside book.conf).
#set document(title: set-title, author: set-author)
#set page(width: 6in, height: 9in, margin: (x: 0.9in, y: 1in), numbering: none)
#set text(size: 11pt, lang: "en")
#set par(justify: false)

#align(center)[
  #v(1.2in)
  #text(size: 28pt, weight: "bold")[#set-title]
  #if set-subtitle != "" [
    #v(0.6em)
    #text(size: 14pt, style: "italic")[#set-subtitle]
  ]
  #v(1.5em)
  #text(size: 14pt)[#set-author]
  #if set-year != "" [
    #v(0.4em)
    #set-year
  ]
]
#pagebreak()

#heading(level: 1, outlined: false)[Contents]
#for vol in set-volumes [
  #v(0.9em)
  #text(weight: "bold")[#vol.label --- #vol.title]
  #if set-contents == "chapters" [
    #for c in vol.chapters [
      #h(1.2em) #c.at(0) --- #c.at(1) \
    ]
  ]
]
