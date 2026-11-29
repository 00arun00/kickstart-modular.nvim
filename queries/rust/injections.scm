; extends

; Parse comments that contain `$` as LaTeX text, so snacks.nvim renders the
; `$...$` / `$$...$$` math in them. Text outside the delimiters parses as plain
; LaTeX words and is left alone. `include-children` keeps nested nodes (doc
; markers and the like) in the injected text.

([(line_comment) (block_comment)] @injection.content
  (#lua-match? @injection.content "%$")
  (#set! injection.language "latex")
  (#set! injection.include-children))
