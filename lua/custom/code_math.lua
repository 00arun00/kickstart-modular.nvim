-- Math in code comments and docstrings is found through the LaTeX injections in
-- queries/<lang>/injections.scm and drawn by snacks.nvim. Snacks hides the
-- `$...$` source behind the image with a conceal extmark, which only takes
-- effect when the window's 'conceallevel' is above 0. Markdown windows get that
-- from render-markdown; code windows need it set here, or the source text past
-- the image's width stays visible.
local M = {}

-- Filetypes whose comments have a LaTeX injection in this config.
M.filetypes = { 'python', 'lua', 'c', 'sh', 'bash', 'rust' }

function M.setup()
  vim.api.nvim_create_autocmd('FileType', {
    group = vim.api.nvim_create_augroup('custom-code-math', { clear = true }),
    pattern = M.filetypes,
    -- `setlocal` keeps the value with this buffer, so other buffers shown in
    -- the same window later are unaffected.
    callback = function() vim.opt_local.conceallevel = 2 end,
  })
end

return M
