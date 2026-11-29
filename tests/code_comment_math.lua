-- Run with: nvim --headless -n -u NONE -i NONE -l tests/code_comment_math.lua
-- Requires snacks.nvim and the python, lua, c, bash, rust and latex parsers.
-- Without -u NONE's default config dir, this checkout's queries would load twice
-- when it is also ~/.config/nvim.
vim.opt.rtp:remove(vim.fn.stdpath 'config')
vim.opt.rtp:prepend(vim.fn.getcwd())
vim.opt.rtp:append(vim.fn.stdpath 'data' .. '/lazy/snacks.nvim')
vim.opt.rtp:append(vim.fn.stdpath 'data' .. '/site')
vim.o.swapfile = false
vim.cmd 'filetype on'
-- The full config maps these filetypes to their parsers; -u NONE does not.
vim.treesitter.language.register('bash', 'sh')
vim.treesitter.language.register('latex', 'tex')
require('snacks').setup { image = { enabled = true } }
local code_math = require 'custom.code_math'
code_math.setup()

local root = vim.fn.tempname()
vim.fn.mkdir(root, 'p')

-- Source text of every math image Snacks would render in `buf`.
local function math_of(buf)
  local found
  Snacks.image.doc.find(buf, function(imgs)
    found = {}
    for _, img in ipairs(imgs) do
      if img.type == 'math' then
        local r = img.range
        table.insert(found, table.concat(vim.api.nvim_buf_get_text(buf, r[1] - 1, r[2], r[3] - 1, r[4], {}), '\n'))
      end
    end
  end)
  assert(vim.wait(5000, function() return found ~= nil end), 'Snacks never finished scanning')
  return found
end

local function math_in(ft, lines)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].filetype = ft
  local found = math_of(buf)
  vim.api.nvim_buf_delete(buf, { force = true })
  return found
end

local function same(what, actual, expected)
  assert(vim.deep_equal(actual, expected), ('%s: expected %s, got %s'):format(what, vim.inspect(expected), vim.inspect(actual)))
end

local langs = Snacks.image.langs()
for _, lang in ipairs { 'python', 'lua', 'c', 'bash', 'rust' } do
  assert(vim.tbl_contains(langs, lang), lang .. ' buffers would not attach the Snacks image renderer')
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
same('c', math_in('c', { '/* $p(x) = \\frac{1}{Z}$ */', '// mean $\\mu$', 'int x;' }), { '$p(x) = \\frac{1}{Z}$', '$\\mu$' })
same('sh', math_in('sh', { '# cost $c^2$', 'echo "$HOME"' }), { '$c^2$' })
same('rust', math_in('rust', { '/// doc $\\sum_i x_i$', 'fn main() {}' }), { '$\\sum_i x_i$' })

-- Unrelated dollar signs are not paired into an equation: pandoc's rule
-- everywhere, plus no quotes or backticks inside inline math in code.
same('sh $VAR pair', math_in('sh', { '# Requires $HOME and $XDG_CONFIG_HOME' }), {})
same('sh quoted', math_in('sh', { '# Set `$HOME` and `$PATH`', '# rsync "$src/" "$dst/"', '# Usage: $0 "$1"' }), {})
same('python $VAR pair', math_in('python', { '# export $PATH or $PYTHONPATH first' }), {})
same('lua amounts', math_in('lua', { '-- costs $5 or $10' }), {})
same('markdown', math_in('markdown', { 'Inline $x^2$ but not $ y $.' }), { '$x^2$' })
-- Plain LaTeX documents keep `$ x $`, which is valid there.
same('tex', math_in('tex', { 'Spaced $ a + b $ and $a + b$.' }), { '$ a + b $', '$a + b$' })

-- Opens `lines` as a real file, in the current window.
local function open(name, lines)
  local path = root .. '/' .. name
  vim.fn.writefile(lines, path)
  vim.cmd.edit(vim.fn.fnameescape(path))
  -- jupytext presents notebooks as Python in the full config.
  if name:match '%.ipynb$' then vim.bo.filetype = 'python' end
  return vim.api.nvim_get_current_buf()
end
local function edit(buf, row, line)
  vim.api.nvim_buf_set_lines(buf, row, row + 1, false, { line })
  vim.api.nvim_exec_autocmds('TextChanged', { buffer = buf })
end
-- Waits for `win` to reach `level` through the editor's own events.
local function settles(win, level, what)
  local ok = vim.wait(3000, function() return vim.wo[win].conceallevel == level end)
  assert(ok, ('%s: expected conceallevel %d, got %d'):format(what, level, vim.wo[win].conceallevel))
end
-- Asserts a level that should not change: scan explicitly, then compare.
local function stays(buf, level, what)
  local done = false
  code_math.update(buf, function() done = true end)
  assert(vim.wait(5000, function() return done end), what .. ': scan never finished')
  assert(vim.wo.conceallevel == level, ('%s: expected conceallevel %d, got %d'):format(what, level, vim.wo.conceallevel))
end
local function has_latex(buf)
  local parser = vim.treesitter.get_parser(buf)
  parser:parse(true)
  return parser:children().latex ~= nil
end

-- Each language raises the level for math and leaves the next buffer alone.
for ext, line in pairs { py = '# $x$', lua = '-- $x$', c = '// $x$', sh = '# $x$', rs = '// $x$' } do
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
edit(cells, 1, 'x = 1')
settles(0, 0, 'math removed')

-- Review case: split, edit an unrelated line, then remove the math.
edit(cells, 1, 'x = 1  # $\\alpha$')
settles(0, 2, 'math re-added')
vim.cmd.split()
local w1, w2 = vim.fn.win_getid(2), vim.fn.win_getid(1)
edit(cells, 3, 'y = 3')
stays(cells, 2, 'unrelated edit')
edit(cells, 1, 'x = 1')
settles(w1, 0, 'split: first window')
settles(w2, 0, 'split: second window')

-- Review case: a window shows another buffer while the math is removed, then
-- comes back to the file.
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

-- Notebooks: no LaTeX injection, no Snacks renderer, no conceallevel change.
for _, case in ipairs {
  { 'notebook.ipynb', { '# %%', 'x = 1  # $\\alpha$', 'def f():', '    """Area $x^2$."""' } },
  { 'notes.py', { '# %% [markdown]', '# Euler $e^{i\\pi}$', '# %%', 'def f():', '    """Area $x^2$."""' } },
} do
  local buf = open(case[1], case[2])
  stays(buf, 0, case[1])
  assert(not has_latex(buf), case[1] .. ': notebook comments were parsed as LaTeX')
  same(case[1], math_of(buf), {})
  assert(vim.b[buf].snacks_image_attached == true, case[1] .. ': Snacks would attach its own renderer')
end

-- Review case: a script that becomes a notebook and is reloaded.
local script = open('becomes.py', { '# %% Fit', 'theta = 1  # $\\theta$' })
settles(0, 2, 'script with math')
vim.api.nvim_buf_set_lines(script, -1, -1, false, { '# %% [markdown]', '# Euler $e^{i\\pi}$' })
vim.cmd.write()
vim.cmd.edit()
-- Released during FileType, before custom.python.markdown records the level
-- it restores when its rendering is toggled off.
assert(vim.wo.conceallevel == 0, 'reload left the raised level for the notebook code to record')
stays(script, 0, 'reloaded as a notebook')
assert(not has_latex(script), 'reloaded notebook comments were parsed as LaTeX')
same('reloaded notebook', math_of(script), {})

-- An equation too wide for a wrapped window is drawn below its line by
-- Snacks; it should start at the math's column, not at column 0.
local wide = open('wide.py', { '    x = 1  # $y$' })
local rendered
local placement = {
  buf = wide,
  opts = { type = 'math', range = { 1, 11, 1, 14 } },
  _render = function(_, marks) rendered = marks end,
}
code_math.prepare(placement)
placement:_render { { virt_lines = { { { 'IMG', 'SnacksImage1' } } } }, { virt_lines = { { { '  ' }, { 'IMG', 'SnacksImage1' } } } } }
same('fallback indent', rendered[1].virt_lines[1][1], { string.rep(' ', 11) })
same('already indented', #rendered[2].virt_lines[1], 2)

vim.fn.delete(root, 'rf')
print 'Code comment math checks passed'
