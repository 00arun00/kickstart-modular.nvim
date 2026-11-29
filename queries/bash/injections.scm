; extends

; Parse comments that contain `$` as LaTeX text, so snacks.nvim renders the
; `$...$` / `$$...$$` math in them. Text outside the delimiters parses as plain
; LaTeX words and is left alone. `include-children` keeps nested nodes (doc
; markers and the like) in the injected text.

; Skip the leading `#`, which LaTeX would read as a macro parameter.
((comment) @injection.content
  (#lua-match? @injection.content "%$")
  (#offset! @injection.content 0 1 0 0)
  (#set! injection.language "latex"))
