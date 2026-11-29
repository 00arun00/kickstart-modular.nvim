-- LaTeX math in code comments and docstrings, drawn by snacks.nvim the same way
-- as Markdown math.
--
-- 1. setup() adds LaTeX injections to comments (and Python docstrings) that
--    contain `$`. Snacks' `latex` images query then finds the math in them.
--    The queries are installed here, not as query files, because they use
--    custom predicates: Neovim raises an error for a predicate with no handler,
--    so a query file would break every context that loads the config's
--    queries without this module (the standalone `-u NONE` tests, say).
-- 2. Notebooks (`.ipynb`, and percent-scripts with `[markdown]` cells) are
--    owned by custom.python.markdown. They get no injection and no renderer,
--    so they look exactly as they did before this module existed.
-- 3. Snacks hides the `$...$` source behind the image with a conceal extmark,
--    which only works when 'conceallevel' is above 0. Every window showing a
--    code buffer gets 2 while the buffer has math and its own global value
--    otherwise. Raising it unconditionally would also activate the conceal of
--    inactive `# %%` markers drawn by custom.python.cells_ui.
-- 4. Inline `$...$` follows pandoc's rule (no whitespace just inside the
--    delimiters). Code buffers also reject quotes and backticks inside, so
--    comments like ``# Set `$HOME` and `$PATH` `` are not equations.
local M = {}

-- Filetypes whose comments have a LaTeX injection.
M.filetypes = { 'python', 'lua', 'c', 'sh', 'bash', 'rust' }

local DELAY = 200

-- Appended to each language's own injections query.
local injections = {
  python = [[
; `include-children` keeps escape-sequence nodes in the injected text: Python
; parses `\r` in `\right` (or `\n` in `\nabla`) as a child of string_content.
(expression_statement
  (string
    (string_content) @injection.content
    (#lua-match? @injection.content "%$")
    (#not-code-math-notebook?)
    (#set! injection.language "latex")
    (#set! injection.include-children)))

; Skip the leading `#`, which LaTeX would read as a macro parameter.
((comment) @injection.content
  (#lua-match? @injection.content "%$")
  (#not-code-math-notebook?)
  (#offset! @injection.content 0 1 0 0)
  (#set! injection.language "latex"))
]],
  lua = [[
((comment) @injection.content
  (#lua-match? @injection.content "%$")
  (#set! injection.language "latex")
  (#set! injection.include-children))
]],
  c = [[
((comment) @injection.content
  (#lua-match? @injection.content "%$")
  (#set! injection.language "latex")
  (#set! injection.include-children))
]],
  bash = [[
((comment) @injection.content
  (#lua-match? @injection.content "%$")
  (#offset! @injection.content 0 1 0 0)
  (#set! injection.language "latex"))
]],
  rust = [[
([(line_comment) (block_comment)] @injection.content
  (#lua-match? @injection.content "%$")
  (#set! injection.language "latex")
  (#set! injection.include-children))
]],
}

-- Replaces snacks.nvim/queries/latex/images.scm; keep in sync with it. The one
-- change is the `code-math-inline?` predicate on `inline_formula`.
local latex_images = [[
((inline_formula
  (#set! image.ext "math.tex"))
  @image.content @image
  (#code-math-inline? @image))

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
]]

local notebooks = {} ---@type table<integer, {tick: integer, value: boolean}>

-- A superset of custom.python.markdown's own check, using text only: this runs
-- inside tree-sitter predicates, where parsing the buffer again is not allowed.
---@param buf integer
function M.notebook(buf)
  if not vim.api.nvim_buf_is_valid(buf) or vim.bo[buf].filetype ~= 'python' then return false end
  local tick = vim.b[buf].changedtick
  local cached = notebooks[buf]
  if cached and cached.tick == tick then return cached.value end
  local value = vim.api.nvim_buf_get_name(buf):match '%.ipynb$' ~= nil
  if not value then
    for _, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
      if (line == '# %%' or line:match '^# %%%% ') and line:find('[markdown]', 1, true) then
        value = true
        break
      end
    end
  end
  notebooks[buf] = { tick = tick, value = value }
  return value
end

---@param text string inline formula including its `$` delimiters
---@param code boolean
function M.inline_ok(text, code)
  if text:match '^%$%s' or text:match '%s%$$' then return false end
  return not (code and text:find '[`"]')
end

local function install_queries()
  vim.treesitter.query.add_predicate('code-math-notebook?', function(_, _, source) return type(source) == 'number' and M.notebook(source) end, { force = true })
  vim.treesitter.query.add_predicate('code-math-inline?', function(match, _, source, pred)
    local nodes = match[pred[2]]
    local node = type(nodes) == 'table' and nodes[#nodes] or nodes
    if not node then return true end
    local ft = type(source) == 'number' and vim.bo[source].filetype or ''
    -- Plain LaTeX documents keep `$ x $`, which is valid there.
    if ft == 'tex' or ft == 'plaintex' then return true end
    return M.inline_ok(vim.treesitter.get_node_text(node, source), ft ~= 'markdown')
  end, { force = true })

  for lang, extra in pairs(injections) do
    local text = {}
    for _, file in ipairs(vim.treesitter.query.get_files(lang, 'injections')) do
      table.insert(text, table.concat(vim.fn.readfile(file), '\n'))
    end
    table.insert(text, extra)
    vim.treesitter.query.set(lang, 'injections', table.concat(text, '\n'))
  end
  vim.treesitter.query.set('latex', 'images', latex_images)
end

local states = {} ---@type table<integer, {timer: uv.uv_timer_t, group: integer}>

local function apply(buf, has_math)
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    local level = has_math and 2 or vim.api.nvim_get_option_value('conceallevel', { scope = 'global', win = win })
    -- `local` scope changes only this buffer's value in the window.
    vim.api.nvim_set_option_value('conceallevel', level, { scope = 'local', win = win })
  end
end

local function detach(buf)
  local state = states[buf]
  if not state then return end
  states[buf] = nil
  state.timer:close()
  pcall(vim.api.nvim_del_augroup_by_id, state.group)
  if vim.api.nvim_buf_is_valid(buf) then apply(buf, false) end
end

---@param buf integer
---@param done? fun() called once the buffer has been scanned and the level applied
function M.update(buf, done)
  if states[buf] and M.notebook(buf) then detach(buf) end
  if not states[buf] then return done and done() end
  Snacks.image.doc.find(buf, function(imgs)
    if states[buf] then
      local has_math = false
      for _, img in ipairs(imgs) do
        has_math = has_math or img.type == 'math'
      end
      apply(buf, has_math)
    end
    if done then done() end
  end)
end

local function schedule(buf)
  local state = states[buf]
  if not state then return end
  state.timer:stop()
  state.timer:start(DELAY, 0, vim.schedule_wrap(function() M.update(buf) end))
end

---@param buf integer
function M.attach(buf)
  if not vim.api.nvim_buf_is_valid(buf) then return end
  if M.notebook(buf) then
    detach(buf)
    -- The Python images query makes Snacks attach its inline renderer to every
    -- Python buffer (scheduled from its own FileType autocmd, so this runs
    -- first). Notebooks draw their math through Markdown shadow buffers.
    vim.b[buf].snacks_image_attached = true
    return
  end
  if states[buf] then return M.update(buf) end
  local group = vim.api.nvim_create_augroup('custom-code-math-' .. buf, { clear = true })
  states[buf] = { timer = assert(vim.uv.new_timer()), group = group }
  vim.api.nvim_create_autocmd({ 'BufWinEnter', 'TextChanged', 'InsertLeave' }, {
    group = group,
    buffer = buf,
    callback = function() schedule(buf) end,
  })
  vim.api.nvim_create_autocmd('BufWipeout', { group = group, buffer = buf, callback = function() detach(buf) end })
  M.update(buf)
end

-- Called by Snacks before placing an image. When a source line is wider than a
-- wrapped window, Snacks draws the image on virtual lines below it, starting at
-- column 0. Indent those to where the math starts, like the in-place images.
---@param p snacks.image.Placement
function M.prepare(p)
  if p._code_math or p.opts.type ~= 'math' or vim.bo[p.buf].filetype == 'markdown' then return end
  p._code_math = true
  local render = p._render
  p._render = function(self, marks)
    local r = self.opts.range
    local line = r and vim.api.nvim_buf_get_lines(self.buf, r[1] - 1, r[1], false)[1]
    local left = line and vim.fn.strdisplaywidth(line:sub(1, r[2])) or 0
    for _, mark in ipairs(marks) do
      for _, virt in ipairs(left > 0 and mark.virt_lines or {}) do
        -- Snacks' own indented lines start with an unhighlighted padding chunk.
        if virt[1] and virt[1][2] then table.insert(virt, 1, { string.rep(' ', left) }) end
      end
    end
    return render(self, marks)
  end
end

function M.setup()
  install_queries()
  vim.api.nvim_create_autocmd('FileType', {
    group = vim.api.nvim_create_augroup('custom-code-math', { clear = true }),
    callback = function(ev)
      if vim.tbl_contains(M.filetypes, ev.match) then
        M.attach(ev.buf)
      else
        detach(ev.buf)
      end
    end,
  })
end

return M
