---@module 'language.util.bufopt'
---@brief Buffer-local options that Neovim 0.13 reads wrongly through `vim.bo[bufnr]`.
---@description
--- For a buffer that is not the current one, `vim.bo[bufnr].spelllang` (and 'spellfile') gives the default on
--- Neovim 0.13, not the buffer's value. Read from within the buffer it is right on every version.

local M = {}

--- The value of the buffer-local option `name` in `bufnr`.
---@param bufnr integer
---@param name "spelllang"|"spellfile"
---@return string
function M.get(bufnr, name)
  return vim.api.nvim_buf_call(bufnr, function()
    return vim.bo[name]
  end)
end

return M
