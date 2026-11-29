-- Math in code comments and docstrings is found through the LaTeX injections in
-- queries/<lang>/injections.scm and drawn by snacks.nvim. Snacks hides the
-- `$...$` source behind the image with a conceal extmark, which only takes
-- effect when the window's 'conceallevel' is above 0. Markdown windows get that
-- from render-markdown; code windows get it here, or the source text past the
-- image's width stays visible.
--
-- The level is raised only while the buffer actually has math. Other extmarks
-- also ask to be concealed, notably the inactive `# %%` markers drawn by
-- custom.python.cells_ui, and those should stay visible in files without math.
local M = {}

-- Filetypes whose comments have a LaTeX injection in this config.
M.filetypes = { 'python', 'lua', 'c', 'sh', 'bash', 'rust' }

local DELAY = 200
local states = {} ---@type table<integer, {timer: uv.uv_timer_t, saved: table<integer, integer>, raised: boolean}>

-- Notebooks are left to custom.python.markdown, which already manages their
-- conceal settings and renders their Markdown cells itself.
local function notebook(buf) return vim.bo[buf].filetype == 'python' and require('custom.python.markdown').applies(buf) end

local function apply(buf, has_math)
  local state = states[buf]
  if not state then return end
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    -- `local` scope changes only this buffer's value in the window, so other
    -- buffers shown there later keep their own setting.
    local opts = { scope = 'local', win = win }
    if has_math then
      if state.saved[win] == nil then state.saved[win] = vim.api.nvim_get_option_value('conceallevel', opts) end
      vim.api.nvim_set_option_value('conceallevel', 2, opts)
    elseif state.raised then
      -- A `:split` copies the raised level into a window with nothing saved;
      -- that window goes back to its own global value.
      local original = state.saved[win] or vim.api.nvim_get_option_value('conceallevel', { scope = 'global', win = win })
      vim.api.nvim_set_option_value('conceallevel', original, opts)
    end
  end
  if not has_math then state.saved = {} end
  state.raised = has_math
end

---@param buf integer
---@param done? fun() called once the buffer has been scanned and the level applied
function M.update(buf, done)
  if not states[buf] then return done and done() end
  Snacks.image.doc.find(buf, function(imgs)
    if not vim.api.nvim_buf_is_valid(buf) then return end
    local has_math = false
    for _, img in ipairs(imgs) do
      if img.type == 'math' then
        has_math = true
        break
      end
    end
    apply(buf, has_math)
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
  if states[buf] or not vim.api.nvim_buf_is_valid(buf) then return end
  if notebook(buf) then
    -- The Python images query makes Snacks attach its inline renderer to every
    -- Python buffer (it schedules that from its own FileType autocmd, so this
    -- runs first). Notebooks already draw their math through Markdown shadow
    -- buffers; mark them attached so Snacks leaves them exactly as before.
    vim.b[buf].snacks_image_attached = true
    return
  end
  states[buf] = { timer = assert(vim.uv.new_timer()), saved = {}, raised = false }
  local group = vim.api.nvim_create_augroup('custom-code-math-' .. buf, { clear = true })
  vim.api.nvim_create_autocmd({ 'BufWinEnter', 'TextChanged', 'InsertLeave' }, {
    group = group,
    buffer = buf,
    callback = function() schedule(buf) end,
  })
  vim.api.nvim_create_autocmd({ 'BufWipeout', 'FileType' }, {
    group = group,
    buffer = buf,
    callback = function(ev)
      -- Switching to another filetype with math injections keeps this state.
      if ev.event == 'FileType' and vim.tbl_contains(M.filetypes, ev.match) then return end
      states[buf].timer:close()
      apply(buf, false)
      states[buf] = nil
      vim.api.nvim_del_augroup_by_id(group)
    end,
  })
  M.update(buf)
end

function M.setup()
  vim.api.nvim_create_autocmd('FileType', {
    group = vim.api.nvim_create_augroup('custom-code-math', { clear = true }),
    pattern = M.filetypes,
    callback = function(ev) M.attach(ev.buf) end,
  })
end

return M
