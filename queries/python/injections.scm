; extends

; Parse docstrings and comments that contain `$` as LaTeX text, so snacks.nvim
; finds `$...$` / `$$...$$` math in them (see queries/python/images.scm).
; Text outside the delimiters parses as plain LaTeX words and is left alone.

; `include-children` keeps escape-sequence nodes in the injected text: Python
; parses `\r` in `\right` (or `\n` in `\nabla`) as a child of string_content,
; and without it those bytes are cut out of the LaTeX source.
(expression_statement
  (string
    (string_content) @injection.content
    (#lua-match? @injection.content "%$")
    (#set! injection.language "latex")
    (#set! injection.include-children)))

; Skip the leading `#`, which LaTeX would read as a macro parameter.
((comment) @injection.content
  (#lua-match? @injection.content "%$")
  (#offset! @injection.content 0 1 0 0)
  (#set! injection.language "latex"))
