---@module 'language.spell.providers.util'
---@brief Shared helpers for external CLI spell providers.
---@description
--- Path resolution and buffer lookup used by the typos/cspell/codespell
--- providers so each doesn't re-implement the same normalization.

local fn = vim.fn
local api = vim.api

local M = {}

---@param p string
---@return boolean
function M.is_absolute(p)
  return p:match("^%a:[/\\]") ~= nil or p:match("^[/\\]") ~= nil
end

---Resolve a CLI-reported path (possibly relative to `base`) to an absolute path.
---@param path string
---@param base string|nil
---@return string
function M.resolve_path(path, base)
  if base and not M.is_absolute(path) then
    path = base .. "/" .. path:gsub("^%.[/\\]", "")
  end
  return fn.fnamemodify(path, ":p")
end

---Return a valid, loaded buffer handle for `path`, or nil.
---@param path string
---@return integer|nil
function M.bufnr_for(path)
  local buf = fn.bufnr(path)
  if buf <= 0 or not api.nvim_buf_is_valid(buf) then
    return nil
  end
  -- `bufnr()` takes the name as a pattern: without a buffer for `a.md` it answers with the one of `a.md.bak`, whose
  -- text a correction would then change.
  local function key(name)
    name = vim.fs.normalize(name)
    return fn.has("win32") == 1 and name:lower() or name
  end
  local want = key(path)
  if key(api.nvim_buf_get_name(buf)) == want then
    return buf
  end
  for _, b in ipairs(api.nvim_list_bufs()) do
    if key(api.nvim_buf_get_name(b)) == want then
      return b
    end
  end
  -- Another spelling of the same file (a link).
  local real = vim.uv.fs_realpath(path)
  return real and real == vim.uv.fs_realpath(api.nvim_buf_get_name(buf)) and buf or nil
end

return M
