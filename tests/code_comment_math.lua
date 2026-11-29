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

-- Snacks conceals the source behind each image; that needs conceallevel > 0.
require('custom.code_math').setup()
for _, ft in ipairs { 'python', 'lua', 'c', 'sh', 'rust' } do
  local buf = vim.api.nvim_create_buf(true, true)
  vim.api.nvim_set_current_buf(buf)
  vim.bo[buf].filetype = ft
  assert(vim.wo.conceallevel == 2, ft .. ': math source would stay visible beside the image')
  vim.api.nvim_buf_delete(buf, { force = true })
end
local text = vim.api.nvim_create_buf(true, true)
vim.api.nvim_set_current_buf(text)
vim.bo[text].filetype = 'text'
assert(vim.wo.conceallevel == 0, 'conceallevel leaked into a buffer without code math')
print 'Code comment math checks passed'
