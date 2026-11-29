-- Run with: nvim --headless -n -u NONE -i NONE -l tests/code_comment_math.lua
-- Requires snacks.nvim, render-markdown.nvim and the python, lua, c,
-- rust, latex and markdown parsers. Image conversion and the terminal are
-- replaced by the deterministic transport in tests/support, so no TeX tools
-- are needed; emitted extmarks stand in for pixels.
local root = vim.fn.getcwd()
local data = vim.fn.stdpath 'data'
-- Without -u NONE's default config dir, this checkout would load twice when it
-- is also ~/.config/nvim.
vim.opt.rtp:remove(vim.fn.stdpath 'config')
vim.opt.rtp:prepend(root)
for _, name in ipairs { 'snacks.nvim', 'render-markdown.nvim' } do
  vim.opt.rtp:append(data .. '/lazy/' .. name)
end
vim.opt.rtp:append(data .. '/site')
vim.o.swapfile = false
vim.cmd 'filetype on'
-- The full config maps these filetypes to their parsers; -u NONE does not.
vim.treesitter.language.register('latex', 'tex')

local spec = require('custom.plugins.snacks')[1]
spec.config(nil, { image = vim.tbl_extend('force', spec.opts.image, { enabled = true }) })
local placeholders = true
local terminal = Snacks.image.terminal
terminal.env = function() return { supported = true, placeholders = placeholders } end
terminal.detect = function(cb) cb() end
terminal.size = function() return { cell_width = 10, cell_height = 20, scale = 1 } end
terminal.request = function() end
local transport = assert(loadfile(root .. '/tests/support/markdown_document.lua'))().transport()
require('custom.markdown.reading').setup()
local renderer = require('custom.plugins.render-markdown')[1]
renderer.config(nil, renderer.opts)
vim.cmd 'runtime plugin/render-markdown.lua'
-- Notebook Markdown cells only draw images in a graphical session.
require('custom.python.images').enabled = function() return true end
require('custom.python.markdown').setup()

local code_math = require 'custom.code_math'
local document = require 'custom.markdown.document'
local ns = Snacks.image.placement.ns
local dir = vim.fn.tempname()
vim.fn.mkdir(dir, 'p')

local function same(what, actual, expected)
  assert(vim.deep_equal(actual, expected), ('%s: expected %s, got %s'):format(what, vim.inspect(expected), vim.inspect(actual)))
end
local function text_of(buf, r) return table.concat(vim.api.nvim_buf_get_text(buf, r[1] - 1, r[2], r[3] - 1, r[4], {}), '\n') end
local function pause(ms)
  vim.wait(ms or 100, function() return false end)
end

-- Source text of every formula code_math finds in `lines`.
local function math_in(ft, lines)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].filetype = ft
  local found = vim.tbl_map(function(img) return text_of(buf, img.range) end, code_math.scan(buf))
  -- custom.python.markdown inspects Python buffers from a scheduled callback.
  vim.schedule(function() vim.api.nvim_buf_delete(buf, { force = true }) end)
  return found
end

-- Opens `lines` as a real file in the current window.
local function open(name, lines)
  local path = dir .. '/' .. name
  vim.fn.writefile(lines, path)
  vim.cmd.edit(vim.fn.fnameescape(path))
  -- jupytext presents notebooks as Python in the full config.
  if name:match '%.ipynb$' then vim.bo.filetype = 'python' end
  return vim.api.nvim_get_current_buf()
end
local function ready(buf, what, ms)
  local ok = vim.wait(ms or 5000, function()
    local status = document.status(buf)
    return status and status.ready
  end)
  assert(ok, (what or 'document') .. ': never became ready ' .. vim.inspect(document.status(buf)))
end
local function edit(buf, row, line)
  vim.api.nvim_buf_set_lines(buf, row, row + 1, false, { line })
  vim.api.nvim_exec_autocmds('TextChanged', { buffer = buf })
end
local function settles(win, level, what)
  local ok = vim.wait(3000, function() return vim.wo[win].conceallevel == level end)
  assert(ok, ('%s: expected conceallevel %d, got %d'):format(what, level, vim.wo[win].conceallevel))
end
-- A level that should not change: wait for the rendered revision, then compare.
local function stays(buf, level, what)
  ready(buf, what)
  pause()
  assert(vim.wo.conceallevel == level, ('%s: expected conceallevel %d, got %d'):format(what, level, vim.wo.conceallevel))
end
-- Image rows (1-based) drawn in `buf`, with C when the source is concealed.
local function drawn(buf)
  local rows = {}
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })) do
    if mark[4].end_row and (mark[4].virt_text or mark[4].virt_lines) then rows[#rows + 1] = (mark[2] + 1) .. (mark[4].conceal and 'C' or '') end
  end
  return table.concat(rows, ' ')
end
-- Waits until custom.python.markdown draws exactly `rows` in a notebook, with
-- the cursor on `row` (outside its Markdown cells).
local function notebook_draws(buf, row, rows, what)
  vim.api.nvim_win_set_cursor(0, { row, 0 })
  local ok = vim.wait(5000, function()
    require('custom.python.markdown').update(buf)
    return drawn(buf) == rows
  end)
  assert(ok, ('%s: expected images %q, got %q'):format(what, rows, drawn(buf)))
end

-- No language gets an images query: Snacks never attaches by itself.
for _, lang in ipairs { 'python', 'lua', 'c', 'rust' } do
  assert(not vim.tbl_contains(Snacks.image.langs(), lang), lang .. ' would attach the Snacks renderer to every buffer')
end

-- Detection per language.
same(
  'python',
  math_in('python', {
    '# Bellman: $v(s) = \\max_a q(s,a)$',
    's = "price $5"',
    'def f():',
    '    """Expected return.',
    '',
    -- `\r` and `\n` are Python escape sequences; they must stay in the LaTeX.
    '    $$E\\left[R_{t+1}\\right] = \\nabla f$$',
    '    """',
  }),
  { '$v(s) = \\max_a q(s,a)$', '$$E\\left[R_{t+1}\\right] = \\nabla f$$' }
)
same('lua', math_in('lua', { '-- rate $\\alpha$', '--- @param x number $x^2$', 'local s = "$5"' }), { '$\\alpha$', '$x^2$' })
same('lua block', math_in('lua', { '--[[', '$$a^2$$', ']]', 'local s = "$x$"' }), { '$$a^2$$' })
same('c', math_in('c', { '/* $p(x) = \\frac{1}{Z}$ */', '// mean $\\mu$', 'int x;' }), { '$p(x) = \\frac{1}{Z}$', '$\\mu$' })
same('rust', math_in('rust', { '/// doc $\\sum_i x_i$', 'fn main() {}' }), { '$\\sum_i x_i$' })
-- Comments on the last line: tree-sitter can report their end past the buffer.
same('rust last line', math_in('rust', { 'fn main() {}', '/// trailing $x$' }), { '$x$' })
same('rust only line', math_in('rust', { '//! crate $\\alpha$' }), { '$\\alpha$' })

-- Unrelated dollar signs are not paired into an equation: pandoc's rule.
same('python $VAR pair', math_in('python', { '# export $PATH or $PYTHONPATH first' }), {})
same('lua amounts', math_in('lua', { '-- costs $5 or $10' }), {})
same('primes', math_in('python', { "# $f'(x)$ and $p(s'|s,a)$" }), { "$f'(x)$", "$p(s'|s,a)$" })
same('escaped and spaced', math_in('python', { '# \\$5 and $y$', '# spaced $ x $ and $ x$ only' }), { '$y$' })
same('digit after closing', math_in('python', { '# ratio $5/$6 per unit' }), {})
-- An even number of backslashes escapes nothing.
same('escaped backslash', math_in('python', { '# \\\\$x$' }), { '$x$' })
-- The scan is linear: long lines of unpaired `$` and `$$` stay cheap.
local started = vim.uv.hrtime()
same('unpaired dollars', math_in('python', { '# ' .. string.rep('costs $5 each ', 20000), '# ' .. string.rep('pid $$ ', 20000) }), {})
local elapsed = (vim.uv.hrtime() - started) / 1e6
assert(elapsed < 300, ('unpaired dollars took %.0f ms'):format(elapsed))
-- `$$` opens display math only when everything before it on its buffer line
-- is indentation, a comment leader, a list bullet and a task checkbox.
same(
  'display prefixes',
  math_in('python', {
    'def f():',
    '    """',
    '    $$r(s,a) = \\mathbb{E}[R]$$',
    '    $$ = \\sum_i x_i$$',
    '    """',
    '# - [x] $$E=mc^2$$',
    '# 2) [?] $$y$$',
  }),
  { '$$r(s,a) = \\mathbb{E}[R]$$', '$$ = \\sum_i x_i$$', '$$E=mc^2$$', '$$y$$' }
)
same('c numbered display', math_in('c', { '// 1. $$x$$', '/* $$z$$ */' }), { '$$x$$', '$$z$$' })
same('display after code', math_in('python', { 'x = 1  # $$a^2$$' }), {})
same('display mid-comment', math_in('python', { '# pid $$ and later $$' }), {})
-- A buffer without `$` is not parsed or walked at all.
local get_parser, parsed = vim.treesitter.get_parser, 0
vim.treesitter.get_parser = function(...)
  parsed = parsed + 1
  return get_parser(...)
end
local plain_c = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_lines(plain_c, 0, -1, false, { '/* no math */', 'int x;' })
vim.bo[plain_c].filetype = 'c'
parsed = 0
same('no dollar', code_math.scan(plain_c), {})
vim.treesitter.get_parser = get_parser
same('no dollar: parses', parsed, 0)
-- Plain LaTeX documents are Snacks' own: `$ x $` is valid there.
local tex = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_lines(tex, 0, -1, false, { 'Spaced $ a + b $ and $a + b$.' })
vim.bo[tex].filetype = 'tex'
local tex_math
Snacks.image.doc.find(tex, function(imgs)
  tex_math = vim.tbl_map(function(img) return text_of(tex, img.range) end, imgs)
end)
assert(vim.wait(5000, function() return tex_math ~= nil end), 'tex scan never finished')
same('tex', tex_math, { '$ a + b $', '$a + b$' })

-- Inline math shares the notes' one-row sizing; display math keeps its size.
local sized = open('sized.py', { 'x = 1  # $a$ and', '# $$b^2$$' })
ready(sized, 'sized')
local srcs = {}
for _, img in pairs(document.new(sized).imgs) do
  srcs[img.opts.range[1]] = img.img.src:match '%.inline%-math%.tex$' and 'inline' or 'display'
end
same('sizing', srcs, { 'inline', 'display' })
same('sizing drawn', drawn(sized), '1C 2C')

-- Reloading or unloading a file keeps its math working.
local reload = open('reload.py', { 'x = 1  # $a^2$', 'y = 2' })
local function drawn_again(what)
  ready(reload, what)
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  vim.api.nvim_exec_autocmds('CursorMoved', { buffer = reload })
  assert(vim.wait(3000, function() return drawn(reload) == '1C' end), what .. ': images ' .. drawn(reload))
  settles(0, 2, what)
end
drawn_again 'first open'
vim.cmd.edit()
drawn_again ':edit'
vim.cmd.edit { bang = true }
drawn_again ':edit!'
vim.cmd.enew()
vim.cmd.bdelete(reload)
vim.cmd.buffer(reload)
drawn_again ':bdelete then :buffer'

-- Only formulas that actually render raise the level: a failed conversion
-- leaves `# %%` markers visible.
transport.hold = true
local failing = open('failing.py', { '# %% a', 'x = 1  # $\\failing$' })
assert(vim.wait(3000, function() return #transport.pending > 0 end), 'no conversion started')
transport.finish_all(true)
transport.hold = false
stays(failing, 0, 'failed conversion')

-- A 2 the user set on a math-free buffer is theirs to keep.
local own = open('own.py', { '# %% a', 'x = 1' })
stays(own, 0, 'own level')
vim.cmd 'setlocal conceallevel=2'
edit(own, 1, 'x = 2')
stays(own, 2, 'user level after an edit')

-- Only Python buffers are checked for notebooks.
local notebook_markdown = require 'custom.python.markdown'
local is_notebook, checked = notebook_markdown.is_notebook, 0
notebook_markdown.is_notebook = function(buf)
  checked = checked + 1
  return is_notebook(buf)
end
open('gate.lua', { '-- $x$' })
same('notebook checks for Lua', checked, 0)
open('gate.py', { '# $x$' })
assert(checked > 0, 'Python buffer was not checked for notebooks')
notebook_markdown.is_notebook = is_notebook

-- Each language raises the level for math and leaves the next buffer alone.
for ext, line in pairs { py = '# $x$', lua = '-- $x$', c = '// $x$', rs = '// $x$' } do
  local buf = open('math.' .. ext, { line })
  settles(0, 2, ext)
  vim.cmd.enew()
  vim.api.nvim_buf_delete(buf, { force = true })
  assert(vim.wo.conceallevel == 0, ext .. ': conceallevel leaked to the next buffer in the window')
end

-- A cell script keeps its `# %%` markers visible until it has math.
local cells = open('cells.py', { '# %% Load data', 'x = 1', '# %% Fit model', 'y = 2' })
stays(cells, 0, 'cells without math')
edit(cells, 1, 'x = 1  # $\\alpha$')
settles(0, 2, 'math added')
-- Images stay on the cursor line outside Insert mode: Neovim's own conceal
-- must not reveal their source there either.
same('concealcursor with math', vim.wo.concealcursor, 'nvc')
edit(cells, 1, 'x = 1')
settles(0, 0, 'math removed')
same('concealcursor without math', vim.wo.concealcursor, vim.go.concealcursor)

-- Split, edit an unrelated line, then remove the math.
edit(cells, 1, 'x = 1  # $\\alpha$')
settles(0, 2, 'math re-added')
vim.cmd.split()
local w1, w2 = vim.fn.win_getid(2), vim.fn.win_getid(1)
edit(cells, 3, 'y = 3')
stays(cells, 2, 'unrelated edit')
edit(cells, 1, 'x = 1')
settles(w1, 0, 'split: first window')
settles(w2, 0, 'split: second window')

-- A window shows another buffer while the math is removed, then comes back.
edit(cells, 1, 'x = 1  # $\\alpha$')
settles(w1, 2, 'math before switching away')
vim.api.nvim_set_current_win(w2)
vim.cmd.enew()
vim.api.nvim_set_current_win(w1)
edit(cells, 1, 'x = 1')
settles(w1, 0, 'math removed in the other window')
vim.api.nvim_set_current_win(w2)
vim.cmd.buffer(cells)
settles(w2, 0, 'window returning to the file')
vim.cmd.only()

-- Notebooks: no LaTeX, no controller, no conceallevel change from this module.
for _, case in ipairs {
  { 'notebook.ipynb', { '# %%', 'x = 1  # $\\alpha$', 'def f():', '    """Area $x^2$."""' }, 3, '' },
  { 'notes.py', { '# %% [markdown]', '# Euler $e^{i\\pi}$', '# %%', 'x = 1  # $\\alpha$', 'def f():', '    """Area $x^2$."""' }, 5, '2C' },
} do
  local buf = open(case[1], case[2])
  pause(300)
  assert(not code_math.owns(buf) and document.status(buf) == nil, case[1] .. ': claimed by code math')
  -- Only Markdown cells draw; code comments and docstrings stay text.
  notebook_draws(buf, case[3], case[4], case[1])
end

-- Notebook Markdown cells render exactly as before: through shadow buffers and
-- Snacks' own rules, so `$ y $` still renders there (unlike notes) and the
-- comment inside a fenced code block does not.
local cell = open('cell.py', { '# %% [markdown]', '# Spaced $ y $ and $z$', '#', '# ```python', '# x = 1  # $w$', '# ```', '# %%', 'x = 1' })
-- Cells draw their images while the cursor is outside them.
vim.api.nvim_win_set_cursor(0, { 8, 0 })
assert(
  vim.wait(5000, function()
    require('custom.python.markdown').update(cell)
    return drawn(cell) == '2C 2C'
  end),
  'notebook cell images: ' .. drawn(cell)
)
local cell_math = {}
for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(cell, ns, 0, -1, { details = true })) do
  if mark[4].end_row then cell_math[#cell_math + 1] = text_of(cell, { mark[2] + 1, mark[3], mark[4].end_row + 1, mark[4].end_col }) end
end
table.sort(cell_math)
same('notebook cell math', cell_math, { '$ y $', '$z$' })

-- A script that becomes a notebook and is reloaded is released during
-- FileType, before custom.python.markdown records the level it restores.
local script = open('becomes.py', { '# %% Fit', 'theta = 1  # $\\theta$' })
settles(0, 2, 'script with math')
vim.api.nvim_buf_set_lines(script, -1, -1, false, { '# %% [markdown]', '# Euler $e^{i\\pi}$' })
vim.cmd.write { mods = { silent = true } }
local recorded
vim.api.nvim_create_autocmd('FileType', { once = true, callback = function() recorded = vim.wo.conceallevel end })
vim.cmd.edit()
same('level seen by the notebook renderer', recorded, 0)
assert(not code_math.owns(script) and document.status(script) == nil, 'reloaded notebook still claimed')
notebook_draws(script, 1, '4C', 'reloaded notebook')

-- And back: a notebook reloaded as a plain script renders its math, and the
-- notebook renderer no longer resets the level on cursor moves.
settles(0, 2, 'notebook rendering')
vim.api.nvim_buf_set_lines(script, 2, -1, false, {})
vim.cmd.write { mods = { silent = true } }
vim.cmd.edit()
ready(script, 'notebook reloaded as script')
settles(0, 2, 'script again')
vim.api.nvim_win_set_cursor(0, { 1, 0 })
vim.api.nvim_exec_autocmds('CursorMoved', { buffer = script })
require('custom.python.markdown').update(script)
pause(200)
assert(vim.wo.conceallevel == 2, 'notebook renderer reset the level of a plain script')
same('script again drawn', drawn(script), '2C')

-- Markdown notes: fenced code examples never render, and inline math follows
-- pandoc's rule (no space inside, no digit after the closing `$`).
local note = open('note.md', {
  '# Note',
  '',
  'Inline $x^2$ but not $ y $, and costs $5 or $6.',
  '',
  '```python',
  '# Bellman: $v(s)$',
  '```',
  '',
  '```lua',
  '-- rate $\\alpha$',
  '```',
  '',
  '```bash',
  '# cost $c^2$',
  '```',
})
ready(note, 'note')
local note_math = {}
for _, img in pairs(document.new(note).imgs) do
  note_math[#note_math + 1] = text_of(note, img.opts.range)
end
same('note math', note_math, { '$x^2$' })
assert(not code_math.owns(note), 'a note was claimed as code')

-- The table preview follows the note's rules too.
local table_note = open('table.md', { '# T', '', '| a | b |', '| - | - |', '| $ y $ | $z$ |', '', 'Text $w$.' })
ready(table_note, 'table note')
local preview = require 'custom.markdown.table_preview'
local model, previewed = preview.model, nil
preview.model = function(source, node, equations)
  previewed = vim.tbl_map(function(item) return text_of(source, item.range) end, equations)
  return model(source, node, equations)
end
vim.api.nvim_win_set_cursor(0, { 5, 2 })
preview.open()
assert(vim.wait(3000, function() return previewed ~= nil end), 'table preview never asked for equations')
preview.model = model
table.sort(previewed)
same('table preview math', previewed, { '$w$', '$z$' })
vim.cmd.only()
vim.cmd.buffer(table_note)

-- Table equations stay out of ordinary placements even in a revision
-- published in Visual mode, when render-markdown does not render (as on master).
local function placed_rows(buf)
  local rows = {}
  for _, img in pairs(document.new(buf).imgs) do
    rows[#rows + 1] = img.opts.range[1]
  end
  table.sort(rows)
  return table.concat(rows, ',')
end
same('table rows', placed_rows(table_note), '7')
local visual_rows
function _G.code_math_visual()
  local controller = document.new(table_note)
  controller:update(true)
  vim.wait(3000, function() return controller.published == controller.version and not controller.materializing end)
  visual_rows = vim.fn.mode() .. ' ' .. placed_rows(table_note)
end
vim.api.nvim_win_set_cursor(0, { 1, 0 })
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes('v<Cmd>lua code_math_visual()<CR><Esc>', true, false, true), 'xt', false)
same('table rows published in Visual mode', visual_rows, 'v 7')
vim.cmd.buffer(note)

-- Typing in a note behaves as before: every image is retired until Normal.
local snaps = {}
function _G.code_math_snap(name)
  pause(150)
  snaps[name] = { mode = vim.fn.mode(), drawn = drawn(vim.api.nvim_get_current_buf()) }
end
local function keys(value) vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(value, true, false, true), 'xt', false) end
vim.api.nvim_win_set_cursor(0, { 1, 0 })
vim.api.nvim_exec_autocmds('CursorMoved', { buffer = note })
pause()
same('note before typing', drawn(note), '3C')
keys 'A!<Cmd>lua code_math_snap("note")<CR><Esc>'
same('note while typing', snaps.note, { mode = 'i', drawn = '' })
ready(note, 'note after typing')
same('note after typing', drawn(note), '3C')

-- Typing in code hides only the cursor line and the lines edited in this
-- session; leaving Insert re-renders everything.
local typing = open('typing.py', { 'x = 1  # $a^2$', 'y = 2', 'z = 3  # $b^2$', 'w = 4' })
ready(typing, 'typing')
vim.api.nvim_win_set_cursor(0, { 4, 0 })
vim.api.nvim_exec_autocmds('CursorMoved', { buffer = typing })
pause()
same('typing: normal', drawn(typing), '1C 3C')
-- Normal and Visual mode keep the cursor line's equation drawn; Insert reveals it.
vim.api.nvim_win_set_cursor(0, { 3, 0 })
vim.api.nvim_exec_autocmds('CursorMoved', { buffer = typing })
pause()
same('typing: cursor line in Normal', drawn(typing), '1C 3C')
keys 'i<Cmd>lua code_math_snap("entered")<CR><Esc>'
same('typing: cursor line in Insert', snaps.entered, { mode = 'i', drawn = '1C' })
vim.api.nvim_win_set_cursor(0, { 1, 0 })
-- Neovim fires CursorMovedI only once typeahead is empty, which never happens
-- inside one fed sequence; <Moved> stands in for that pause.
keys((table.concat {
  'A x<Cmd>lua code_math_snap("typed")<CR>',
  '<Down><Down><Moved><Cmd>lua code_math_snap("left")<CR>',
  -- A new line above the second equation moves its source down one row.
  '<Up><Up><End><CR>new<Moved><Cmd>lua code_math_snap("shifted")<CR>',
  '<Down><Down><Moved><Cmd>lua code_math_snap("onto")<CR>',
  -- Shown again after being hidden: drawn from where its source is now.
  '<Down><Moved><Cmd>lua code_math_snap("away")<CR>',
  '<Esc>',
}):gsub('<Moved>', '<Cmd>doautocmd CursorMovedI<CR>'))
same('typing: cursor line hidden', snaps.typed, { mode = 'i', drawn = '3C' })
same('typing: edited line stays source, new cursor line hidden', snaps.left, { mode = 'i', drawn = '' })
same('typing: moved equation follows its source', snaps.shifted, { mode = 'i', drawn = '4C' })
same('typing: moved equation hidden under the cursor', snaps.onto, { mode = 'i', drawn = '' })
same('typing: moved equation shown at its new row', snaps.away, { mode = 'i', drawn = '4C' })
ready(typing, 'typing after Insert')
vim.api.nvim_win_set_cursor(0, { 2, 0 })
vim.api.nvim_exec_autocmds('CursorMoved', { buffer = typing })
pause()
same('typing: re-rendered', drawn(typing), '1C 4C')

-- Edits that enter Insert from Normal (`o`, `cc`, `cw`) keep other equations;
-- so does an edit while a placement has not drawn yet, which is retired
-- rather than drawn at its old row.
local controller = document.new(typing)
local function reset(what)
  vim.api.nvim_buf_set_lines(typing, 0, -1, false, { 'x = 1  # $a^2$', 'y = 2', 'z = 3  # $b^2$', 'w = 4' })
  vim.api.nvim_exec_autocmds('TextChanged', { buffer = typing })
  ready(typing, what)
end
for _, case in ipairs { { 'o', '1C 4C' }, { 'cc', '1C 3C' }, { 'cw', '1C 3C' } } do
  reset(case[1])
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  keys(case[1] .. 'q<Cmd>lua code_math_snap("' .. case[1] .. '")<CR><Esc>')
  same('typing: ' .. case[1], snaps[case[1]], { mode = 'i', drawn = case[2] })
end
reset 'before undrawn'
local undrawn
for _, p in pairs(controller.imgs) do
  if p.opts.range[1] == 3 then undrawn = p end
end
-- Model a placement that never drew: no extmarks.
undrawn:del()
undrawn.eids = {}
vim.api.nvim_win_set_cursor(0, { 1, 0 })
local survived
function _G.code_math_undrawn()
  pause()
  survived = controller.imgs[undrawn.id] ~= nil
end
keys 'Aq<Cmd>lua code_math_undrawn()<CR><Esc>'
same('typing: undrawn placement survived an edit', survived, false)

-- A comment on the last line renders, and nothing is reported.
local notified, notify = {}, vim.notify
vim.notify = function(msg) notified[#notified + 1] = msg end
local crate = open('crate.rs', { '//! crate $\\alpha$' })
ready(crate, 'crate')
pause()
vim.notify = notify
same('crate drawn', drawn(crate), '1C')
same('crate notifications', notified, {})

-- Undoing a line-by-line substitution costs one re-render, not a pass over
-- every formula per changed line.
local many = {}
for i = 1, 1500 do
  many[i] = ('x%d = %d  # $a_{%d}$'):format(i, i, i)
end
local undo = open('undo.py', many)
-- Converting many fresh images takes a while on a cold cache.
ready(undo, 'undo', 60000)
local changed_at = vim.uv.hrtime()
vim.cmd 'silent g/^/s/ = / == /'
vim.cmd 'silent undo'
local changed_ms = (vim.uv.hrtime() - changed_at) / 1e6
assert(changed_ms < 250, ('substitute and undo over 1500 formulas took %.0f ms'):format(changed_ms))
-- Normal-mode edits leave placements alone until TextChanged re-renders.
pause()
same('undo kept until re-render', select(2, drawn(undo):gsub('C', '')), 1500)
vim.api.nvim_exec_autocmds('TextChanged', { buffer = undo })
ready(undo, 'after undo', 60000)
same('undo drawn', select(2, drawn(undo):gsub('C', '')), 1500)
-- While typing, the edits of one tick share one pass over the formulas.
function _G.code_math_bulk()
  local at = vim.uv.hrtime()
  vim.cmd 'silent g/^/s/ = / == /'
  vim.cmd 'silent undo'
  pause()
  changed_ms = (vim.uv.hrtime() - at) / 1e6 - 100
end
keys 'i<Cmd>lua code_math_bulk()<CR><Esc>'
assert(changed_ms < 250, ('substitute and undo while typing took %.0f ms'):format(changed_ms))

-- No inline renderer, no raised level (and no controller).
placeholders = false
local plain = open('plain.py', { '# $x$' })
pause(300)
assert(document.status(plain) == nil and vim.wo.conceallevel == 0, 'level raised without an image renderer')
placeholders = true

-- An equation that cannot overlay its line is drawn below it by Snacks; it
-- starts at the math's screen column, clamped to stay in the window.
local wide = open('wide.py', { '' })
vim.cmd 'vsplit'
vim.cmd 'vertical resize 40'
vim.wo.wrap, vim.wo.number, vim.wo.signcolumn = true, false, 'no'
local function indent(line, col, width, wins)
  vim.api.nvim_buf_set_lines(wide, 0, -1, false, { line })
  local rendered
  local placement = {
    buf = wide,
    opts = { type = 'math', range = { 1, col, 1, col + 3 } },
    _state = { loc = { width = width } },
    wins = function() return wins or { vim.api.nvim_get_current_win() } end,
    _render = function(_, marks) rendered = marks end,
  }
  code_math.prepare(placement)
  placement:_render { { virt_lines = { { { 'IMG', 'SnacksImage1' } } } }, { virt_lines = { { { '  ' }, { 'IMG', 'SnacksImage1' } } } } }
  same('already indented', #rendered[2].virt_lines[1], 2)
  local first = rendered[1].virt_lines[1][1]
  return first[2] and 0 or #first[1]
end
same('fallback indent', indent('    x = 1  # $y$', 11, 8), 11)
same('wrapped line', indent(string.rep('x', 95) .. ' $y$', 96, 8), 16)
same('clamped', indent(string.rep('x', 38) .. ' $y$', 39, 8), 32)
same('tab prefix', indent('\t# $y$ text', 3, 8), 10)
-- Several windows share one buffer-wide layout: the narrowest one decides.
vim.cmd.only()
vim.o.columns = 120
local wider = vim.api.nvim_get_current_win()
vim.cmd 'vsplit'
local narrow = vim.api.nvim_get_current_win()
vim.wo.wrap, vim.wo.number, vim.wo.signcolumn = true, false, 'no'
vim.api.nvim_win_set_width(wider, 44)
vim.api.nvim_win_set_width(narrow, 30)
local function text_width(win)
  local info = vim.fn.getwininfo(win)[1]
  return info.width - info.textoff
end
local a, b = text_width(wider), text_width(narrow)
assert(b < a and (95 % a) % b ~= 95 % b, ('windows do not separate the layouts: %d, %d'):format(a, b))
same('narrowest window', indent(string.rep('x', 95) .. ' $y$', 95, 8, { wider, narrow }), 95 % b)
vim.cmd.only()

assert(next(transport.images), 'no image went through the controlled transport')
vim.fn.delete(dir, 'rf')
print 'Code comment math checks passed'
