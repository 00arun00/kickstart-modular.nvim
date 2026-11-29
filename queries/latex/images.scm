; Replaces snacks.nvim's latex images query (no `; extends`: the config
; directory comes first on 'runtimepath', so this file becomes the base query).
; Keep in sync with snacks.nvim/queries/latex/images.scm.
;
; The one change: inline `$...$` follows pandoc's rule and is math only when no
; whitespace sits just inside the delimiters. Otherwise comments such as
; `# Requires $HOME and $XDG_CONFIG_HOME` or `-- $5 or $10` render the text
; between two unrelated dollar signs as an equation.

((inline_formula
  (#set! image.ext "math.tex"))
  @image.content @image
  (#not-lua-match? @image "^%$%s")
  (#not-lua-match? @image "%s%$$"))

(displayed_equation
  (#set! image.ext "math.tex"))
  @image.content @image

((math_environment
  (#set! image.ext "math.tex"))
  @image.content @image
  (#not-has-ancestor? @image "displayed_equation" "math_environment"))

(graphics_include
  (_ (path) @image.src)
) @image
