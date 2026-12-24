---@module 'language.spell.providers.codespell'
---@brief Spell scanning via the `codespell` CLI (async).
---@description
--- codespell prints `path:line: typo ==> corrections` (no column; it is looked
--- up in the line). Used for
--- cwd/path scopes when configured. codespell exits non-zero when it finds
--- typos, so the exit code is ignored and stdout is parsed. Common vendor
--- directories are skipped.

require("language.@types")
require("language.spell.@types")

local fn = vim.fn
local job = require("language.util.job")
local putil = require("language.spell.providers.util")
local notify = require("lib.nvim.notify").create("[language.spell]")

local M = {}

M.name = "codespell"
M.supports = { buffer = false, cwd = true, grammar = false }

---@see LanguageSpellProvider
---@return boolean
function M.available()
  return fn.executable("codespell") == 1
end

---Parse codespell output into issues. Public for testing.
---@param out string
---@param base string|nil
---@return LanguageSpellIssue[]
function M.parse(out, base)
  ---@type LanguageSpellIssue[]
  local issues = {}
  local line_at = putil.line_reader()
  ---@type table<string, integer>  where the search for the next one of the same word on a line starts
  local behind = {}
  for line in out:gmatch("[^\r\n]+") do
    -- "path:line: typo ==> correction[, correction...]"
    local path, lnum, word, corr = line:match("^(.-):(%d+):%s*(%S+)%s*==>%s*(.+)$")
    if path and word then
      local abs = putil.resolve_path(path, base)
      ---@type string[]
      local suggestions = {}
      for s in tostring(corr):gmatch("[^,]+") do
        suggestions[#suggestions + 1] = vim.trim(s)
      end
      -- codespell names no column: the word is looked up on its line. One finding is printed per occurrence.
      local at = abs .. "\0" .. lnum .. "\0" .. word
      local found = (line_at(abs, tonumber(lnum) or 1) or ""):find(word, behind[at] or 1, true)
      behind[at] = found and found + #word or behind[at]
      local col = found or 1
      ---@type LanguageSpellIssue
      local issue = {
        bufnr = putil.bufnr_for(abs),
        path = abs,
        lnum = tonumber(lnum) or 1,
        col = col,
        end_col = col + #word,
        word = word,
        kind = "spell",
        source = "codespell",
        suggestions = #suggestions > 0 and suggestions or nil,
      }
      issues[#issues + 1] = issue
    end
  end
  return issues
end

---Async scan of a cwd/path scope.
---@param scope LanguageScope
---@param _cfg LanguageSpellCfg
---@param cb fun(issues: LanguageSpellIssue[])
---@return Language.Job|nil
function M.scan_async(scope, _cfg, cb)
  if not M.available() then
    cb({})
    return nil
  end

  local skip = { "--skip=.git,node_modules,.venv,dist,build,target,*.min.*,*.lock" }
  local base, argv
  if scope.kind == "path" and scope.path then
    if fn.isdirectory(scope.path) == 1 then
      base, argv = scope.path, { "codespell", "." }
    else
      base, argv = nil, { "codespell", scope.path }
    end
  else
    base, argv = fn.getcwd(), { "codespell", "." }
  end
  vim.list_extend(argv, skip)

  return job.run(argv, {
    cwd = base,
    timeout_ms = 20000,
    on_done = function(ok, out, err)
      -- codespell exits non-zero when it finds typos (see header), so exit
      -- code alone can't tell a real failure apart from a normal "found
      -- something" run. But a real failure (timeout, the process never
      -- starting, a crash) also leaves stdout empty -- and an empty result
      -- from *that* is indistinguishable from a genuinely clean tree
      -- (ERR-11) unless it's reported here.
      if not ok and out == "" then
        notify.warn(
          ("codespell: scan produced no output (%s); results may be incomplete"):format(
            err ~= "" and err or "unknown failure"
          )
        )
      end
      cb(M.parse(out or "", base))
    end,
  })
end

return M
