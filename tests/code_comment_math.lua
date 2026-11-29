-- Run with: nvim --headless -n -u NONE -i NONE -l tests/code_comment_math.lua
-- Requires snacks.nvim and the python, lua, c, bash, rust and latex parsers.
-- Without -u NONE's default config dir, this checkout's queries would load twice
-- when it is also ~/.config/nvim, doubling every injection.
vim.opt.rtp:remove(vim.fn.stdpath 'config')
vim.opt.rtp:prepend(vim.fn.getcwd())
vim.opt.rtp:append(vim.fn.stdpath 'data' .. '/lazy/snacks.nvim')
vim.opt.rtp:append(vim.fn.stdpath 'data' .. '/site')
vim.o.swapfile = false
-- The full config maps sh buffers to the bash parser; -u NONE does not.
vim.treesitter.language.register('bash', 'sh')
require('snacks').setup { image = { enabled = true } }

-- Returns the source text of every math image Snacks would render.
local function math_in(ft, lines)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].filetype = ft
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
  assert(vim.wait(5000, function() return found ~= nil end), ft .. ': Snacks never finished scanning')
  vim.api.nvim_buf_delete(buf, { force = true })
  return found
end

local function same(ft, actual, expected)
  assert(vim.deep_equal(actual, expected), ('%s: expected %s, got %s'):format(ft, vim.inspect(expected), vim.inspect(actual)))
end

local langs = Snacks.image.langs()
for _, lang in ipairs { 'python', 'lua', 'c', 'bash', 'rust' } do
  assert(vim.tbl_contains(langs, lang), lang .. ' buffers would not attach the Snacks image renderer')
end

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

-- Snacks conceals the source behind each image; that needs conceallevel > 0,
-- but only while the buffer has math. Notebooks keep their own settings.
local code_math = require 'custom.code_math'
code_math.setup()
local root = vim.fn.tempname()
vim.fn.mkdir(root, 'p')

-- Waits for a scan of `buf`, then returns the current window's level.
local function level(buf)
  local done = false
  code_math.update(buf, function() done = true end)
  assert(vim.wait(5000, function() return done end), 'code_math never finished scanning')
  return vim.wo.conceallevel
end
local function open(name, ft, lines)
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(buf, root .. '/' .. name)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_set_current_buf(buf)
  vim.bo[buf].filetype = ft
  return buf
end

for ft, line in pairs { python = '# $x$', lua = '-- $x$', c = '// $x$', sh = '# $x$', rust = '// $x$' } do
  local buf = open('math.' .. ft, ft, { line })
  assert(level(buf) == 2, ft .. ': math source would stay visible beside the image')
  vim.api.nvim_buf_delete(buf, { force = true })
  assert(vim.wo.conceallevel == 0, ft .. ': conceallevel leaked to the next buffer in the window')
end

-- A cell script without math keeps its `# %%` markers visible; adding math
-- raises the level and removing it restores the original.
local cells = open('cells.py', 'python', { '# %% Load data', 'x = 1', '# %% Fit model', 'y = 2' })
assert(level(cells) == 0, 'a cell script without math had its markers concealed')
vim.api.nvim_buf_set_lines(cells, 1, 2, false, { 'x = 1  # $\\alpha$' })
assert(level(cells) == 2, 'math added to a script was not concealed')
vim.api.nvim_buf_set_lines(cells, 1, 2, false, { 'x = 1' })
assert(level(cells) == 0, 'conceallevel stayed raised after the math was removed')
vim.api.nvim_buf_delete(cells, { force = true })

-- Notebooks and Markdown-cell scripts belong to custom.python.markdown.
for _, case in ipairs {
  { 'notebook.ipynb', { '# %%', 'x = 1  # $\\alpha$' } },
  { 'notes.py', { '# %% [markdown]', '# Intro', '# %%', 'x = 1  # $\\alpha$' } },
} do
  local buf = open(case[1], 'python', case[2])
  assert(level(buf) == 0, case[1] .. ': code_math changed conceallevel in a notebook')
  vim.api.nvim_buf_delete(buf, { force = true })
end

local text = open('notes.txt', 'text', { '$x$' })
assert(vim.wo.conceallevel == 0, 'conceallevel leaked into a buffer without code math')
vim.api.nvim_buf_delete(text, { force = true })
vim.fn.delete(root, 'rf')
print 'Code comment math checks passed'
