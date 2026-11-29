; extends

; snacks.nvim only attaches its inline image renderer to languages that have an
; `images` query. Python has no images of its own: the math comes from the
; LaTeX injected into docstrings and comments (see injections.scm here),
; which snacks' own `latex` images query picks up.
