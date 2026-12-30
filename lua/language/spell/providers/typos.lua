---@module 'language.spell.providers.typos'
---@brief Fast tree-wide spell scanning via the `typos` CLI (async).
---@description
--- `typos --format json` emits one JSON object per finding (JSON Lines) and is
--- very fast over a whole directory tree (respecting .gitignore). Used for
--- cwd/path scopes so we never load every file into a scratch buffer. Runs
--- through the argv job runner (non-blocking, cancellable). `typos` exits
--- non-zero when it finds typos, so the exit code is ignored and stdout is
--- always parsed.

require("language.@types")
require("language.spell.@types")

local fn = vim.fn
local job = require("language.util.job")
local putil = require("language.spell.providers.util")
local notify = require("lib.nvim.notify").create("[language.spell]")

local M = {}

M.name = "typos"
M.supports = { buffer = false, cwd = true, grammar = false }

---@see LanguageSpellProvider
---@return boolean
function M.available()
  return require("language.util.installed")("typos")
end

---@internal
---Parse typos JSON-lines output into issues.
---@param out string
---@param base string|nil    directory the paths are relative to (nil = absolute)
---@return LanguageSpellIssue[]
local function parse(out, base)
  ---@type LanguageSpellIssue[]
  local issues = {}
  for line in out:gmatch("[^\r\n]+") do
    local ok, obj = pcall(vim.json.decode, line)
    if ok and type(obj) == "table" and obj.type == "typo" and type(obj.typo) == "string" then
      local path = putil.resolve_path(obj.path or "", base)
      local col = (obj.byte_offset or 0) + 1
      issues[#issues + 1] = {
        bufnr = putil.bufnr_for(path),
        path = path,
        lnum = obj.line_num or 1,
        col = col,
        end_col = col + #obj.typo,
        word = obj.typo,
        kind = "spell",
        source = "typos",
        suggestions = type(obj.corrections) == "table" and obj.corrections or nil,
      }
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

  local base, argv
  if scope.kind == "path" and scope.path then
    if fn.isdirectory(scope.path) == 1 then
      base = scope.path
      argv = { "typos", "--format", "json" }
    else
      base = nil
      argv = { "typos", "--format", "json", scope.path }
    end
  else
    base = fn.getcwd()
    argv = { "typos", "--format", "json" }
  end

  return job.run(argv, {
    cwd = base,
    timeout_ms = 20000,
    on_done = function(ok, out, err)
      -- `typos` exits non-zero when it finds typos (see header), so exit
      -- code alone can't tell a real failure apart from a normal "found
      -- something" run. But a real failure (timeout, the process never
      -- starting, a crash) also leaves stdout empty -- and an empty result
      -- from *that* is indistinguishable from a genuinely clean tree
      -- (ERR-11) unless it's reported here.
      if not ok and out == "" then
        notify.warn(
          ("typos: scan produced no output (%s); results may be incomplete"):format(
            err ~= "" and err or "unknown failure"
          )
        )
      end
      cb(parse(out or "", base))
    end,
  })
end

return M
