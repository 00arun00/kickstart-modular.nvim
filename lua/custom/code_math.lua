-- LaTeX math in code comments and Python docstrings, drawn like Markdown math.
--
-- A comment scan over the buffer's own syntax tree finds `$...$` and
-- `$$...$$`; custom.markdown.document places the images, with this module as
-- its finder. There are no query files and no injections, so notebooks,
-- their Markdown shadow buffers and code blocks inside Markdown notes never
-- see this module.
local M = {}

-- Nodes whose text may hold math, per tree-sitter language.
local captures = {
  python = '(comment) @c (expression_statement (string (string_content) @c))',
  lua = '(comment) @c',
  c = '(comment) @c',
  rust = '[(line_comment) (block_comment)] @c',
}
local queries = {} ---@type table<string, vim.treesitter.Query>
local states = {} ---@type table<integer, {math: boolean, raised?: boolean, group: integer, doc?: table}>

---@param buf integer
function M.owns(buf) return states[buf] ~= nil end

-- Pandoc's rule for inline `$...$`: no whitespace just inside the delimiters
-- and no digit right after the closing one. Arguments are single characters
-- ('' past the end of the line).
local function opens(first) return first ~= '' and not first:match '%s' end
local function closes(last, after) return last ~= '' and not last:match '%s' and not after:match '%d' end
---@param first string after the opening `$`
---@param last string before the closing `$`
---@param after string after the closing `$`
function M.inline_ok(first, last, after) return opens(first) and closes(last, after) end

-- A `$` after an odd number of backslashes is a literal dollar.
local function escaped(line, k)
  local n = 0
  while line:sub(k - n - 1, k - n - 1) == '\\' do
    n = n + 1
  end
  return n % 2 == 1
end

-- An opening `$$` must start its line after at most: indentation, a comment
-- leader, a list bullet and a task checkbox. Returns the index where that
-- prefix ends; `x = 1  # $$a$$` is therefore not display math.
local leaders = { '///', '//', '/%*', '%-%-%-', '%-%-', '#', '%*' }
local function prefix_end(line)
  local i = line:match '^%s*()'
  for _, leader in ipairs(leaders) do
    local j = line:match('^' .. leader .. '%s*()', i)
    if j then
      i = j
      break
    end
  end
  i = line:match('^[-*+]%s+()', i) or line:match('^%d+[.)]%s+()', i) or i
  return line:match('^%[.%]%s*()', i) or i
end

-- Formulas inside one node, as Snacks ranges { row, col, end_row, end_col }
-- (1-based rows, 0-based columns, exclusive end). `lines` holds the whole
-- buffer and the node spans rows sr..er (0-based) from column sc to ec, so a
-- node reported past the last line is never read beyond it. One pass: inline
-- math stays on its line, and whether a `$` closes depends only on its own
-- neighbours, so an opener without a closer ends that line. An unclosed `$$`
-- is literal: a second pass ignores `$$` openers from that point on.
local function formulas(lines, sr, sc, er, ec, blocked)
  local out, open = {}, nil
  for row = sr, math.min(er, #lines - 1) do
    local line = lines[row + 1]
    local k, last, plen = row == sr and sc + 1 or 1, row == er and math.min(ec, #line) or #line, nil
    while true do
      local s = line:find('$', k, true)
      if not s or s > last then break end
      if escaped(line, s) then
        k = s + 1
      elseif s < last and line:sub(s + 1, s + 1) == '$' then
        if open then
          out[#out + 1] = { open[1] + 1, open[2] - 1, row + 1, s + 1 }
          open = nil
        else
          plen = plen or prefix_end(line)
          local allowed = not blocked or row < blocked[1] or (row == blocked[1] and s < blocked[2])
          if s == plen and allowed then open = { row, s } end
        end
        k = s + 2
      elseif not open and opens(line:sub(s + 1, s + 1)) then
        local j = line:find('$', s + 1, true)
        while j and j <= last and (escaped(line, j) or not closes(line:sub(j - 1, j - 1), line:sub(j + 1, j + 1))) do
          j = line:find('$', j + 1, true)
        end
        if not (j and j <= last) then break end
        out[#out + 1] = { row + 1, s - 1, row + 1, j }
        k = j + 1
      else
        k = s + 1
      end
    end
  end
  if open then return formulas(lines, sr, sc, er, ec, open) end
  return out
end

-- A Snacks document match, converted the way Snacks converts Markdown math.
local function image(buf, content, range)
  local img = { ext = 'math.tex', type = 'math', lang = 'latex', content = content, range = range, pos = { range[1], range[2] } }
  Snacks.image.doc.transforms.latex(img, { buf = buf, lang = 'latex', meta = {} })
  local cache = Snacks.image.config.cache
  vim.fn.mkdir(cache, 'p')
  img.src = ('%s/%s-content.%s'):format(cache, vim.fn.sha256(img.content):sub(1, 8), img.ext)
  if vim.fn.filereadable(img.src) == 0 then vim.fn.writefile(vim.split(img.content, '\n'), img.src) end
  return img
end

---@param buf integer
---@return snacks.image.match[]
function M.scan(buf)
  local lang = vim.treesitter.language.get_lang(vim.bo[buf].filetype) or ''
  if not (captures[lang] and Snacks.image.config.math.enabled) then return {} end
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  -- Most code has no `$` at all: skip parsing and node iteration for it.
  if not vim.iter(lines):any(function(line) return line:find('$', 1, true) ~= nil end) then return {} end
  local ok, parser = pcall(vim.treesitter.get_parser, buf, lang)
  if not (ok and parser) then return {} end
  queries[lang] = queries[lang] or vim.treesitter.query.parse(lang, captures[lang])
  local imgs = {}
  for _, node in queries[lang]:iter_captures(parser:parse()[1]:root(), buf) do
    local sr, sc, er, ec = node:range()
    for _, r in ipairs(formulas(lines, sr, sc, er, ec)) do
      local text = table.concat(vim.api.nvim_buf_get_text(buf, r[1] - 1, r[2], r[3] - 1, r[4], {}), '\n')
      imgs[#imgs + 1] = image(buf, text, r)
    end
  end
  return imgs
end

-- The only writer of the window's conceal options here. While `buf` has drawn
-- math, every window showing it gets conceallevel 2 and concealcursor 'nvc':
-- images stay on the cursor line in Normal and Visual mode, and the document
-- controller reveals source while typing. Once math is gone, a window still at
-- those values returns to its global ones, only in a buffer this module
-- raised, so values the user set on a math-free buffer are left alone. No
-- per-window values are remembered, so splits and windows returning to the
-- buffer cannot go stale. The level matters beyond Snacks:
-- custom.python.cells_ui hides inactive `# %%` markers whenever it is above 0.
local options = { conceallevel = 2, concealcursor = 'nvc' }
local function sync(buf, state)
  state.raised = state.raised or state.math
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    for name, value in pairs(options) do
      -- `local` scope changes only this buffer's value in the window.
      if state.math then
        vim.api.nvim_set_option_value(name, value, { scope = 'local', win = win })
      elseif state.raised and vim.wo[win][name] == value then
        vim.api.nvim_set_option_value(name, vim.api.nvim_get_option_value(name, { scope = 'global', win = win }), { scope = 'local', win = win })
      end
    end
  end
end

-- Finder for the document controller, used instead of Snacks.image.doc.find.
function M.find(buf, cb) cb(M.scan(buf)) end

local function release(buf)
  local state = states[buf]
  if not state then return end
  states[buf] = nil
  pcall(vim.api.nvim_del_augroup_by_id, state.group)
  if state.doc then state.doc:close() end
  state.math = false
  if vim.api.nvim_buf_is_valid(buf) then sync(buf, state) end
end

local function claim(buf)
  if states[buf] then return end
  local state = { math = false, group = vim.api.nvim_create_augroup('custom-code-math-' .. buf, { clear = true }) }
  states[buf] = state
  vim.api.nvim_create_autocmd('BufWinEnter', { group = state.group, buffer = buf, callback = function() sync(buf, state) end })
  -- Unloading (`:edit`, `:bdelete`) closes the document controller; FileType
  -- claims the buffer again when it is loaded.
  vim.api.nvim_create_autocmd({ 'BufUnload', 'BufWipeout' }, { group = state.group, buffer = buf, callback = function() release(buf) end })
  -- Only the inline (placeholder) renderer conceals source. Without it the
  -- level never rises: only the controller reports drawn math.
  if Snacks.image.config.enabled == false or not Snacks.image.config.doc.inline then return end
  Snacks.image.terminal.detect(function()
    if states[buf] ~= state or not Snacks.image.terminal.env().placeholders then return end
    state.doc = require('custom.markdown.document').new(buf, {
      find = M.find,
      -- Count what was placed, not what was found: formulas whose conversion
      -- failed draw nothing and must not hide `# %%` markers.
      on_publish = function(count)
        if states[buf] ~= state then return end
        state.math = count > 0
        sync(buf, state)
      end,
    })
  end)
end

local function wanted(buf)
  local lang = vim.treesitter.language.get_lang(vim.bo[buf].filetype)
  if captures[lang] == nil or vim.bo[buf].buftype ~= '' then return false end
  return lang ~= 'python' or not require('custom.python.markdown').is_notebook(buf)
end

-- Called by Snacks before every update of a placement (on_update_pre); wraps
-- its renderer once. Math that cannot overlay its source (text follows it, or
-- the line is wider than a wrapped window) is drawn on virtual lines below at
-- column 0. Indent those lines to the formula's screen column: modulo the text
-- width of the narrowest window when any window wraps, clamped so the image
-- stays inside that window.
---@param p snacks.image.Placement
function M.prepare(p)
  if p._code_math or not states[p.buf] then return end
  p._code_math = true
  local render = p._render
  p._render = function(self, marks)
    local r, loc = self.opts.range, self._state and self._state.loc
    local line = r and vim.api.nvim_buf_get_lines(self.buf, r[1] - 1, r[1], false)[1]
    if line and loc then
      -- Decorations are buffer-wide: lay out for the narrowest window.
      local left, width, wrap = vim.fn.strdisplaywidth(line:sub(1, r[2])), math.huge, false
      for _, win in ipairs(self:wins()) do
        local info = vim.fn.getwininfo(win)[1]
        width = math.min(width, info.width - info.textoff)
        wrap = wrap or vim.wo[win].wrap
      end
      if wrap and width < math.huge then left = left % width end
      left = math.max(0, math.min(left, width - loc.width))
      for _, mark in ipairs(marks) do
        for _, virt in ipairs(left > 0 and mark.virt_lines or {}) do
          -- Snacks' own indented lines already start with an unhighlighted chunk.
          if virt[1] and virt[1][2] then table.insert(virt, 1, { string.rep(' ', left) }) end
        end
      end
    end
    return render(self, marks)
  end
end

function M.setup()
  vim.api.nvim_create_autocmd('FileType', {
    group = vim.api.nvim_create_augroup('custom-code-math', { clear = true }),
    callback = function(ev)
      -- Runs synchronously, so a script reloaded as a notebook is released
      -- before custom.python.markdown (scheduled) records window levels.
      if wanted(ev.buf) then
        claim(ev.buf)
      else
        release(ev.buf)
      end
    end,
  })
end

return M
