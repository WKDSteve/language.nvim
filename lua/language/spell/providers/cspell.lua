---@module 'language.spell.providers.cspell'
---@brief Spell scanning via the `cspell` CLI (async, code-aware).
---@description
--- cspell understands CamelCase/snake_case and code out of the box. Output
--- (`cspell lint --no-color --no-summary --no-progress`) is one line per
--- finding: `path:line:col - Unknown word (word)`. Used for cwd/path scopes.
--- cspell exits non-zero when it finds issues, so the exit code is ignored.
--- Suggestions are not requested (the action menu falls back to native
--- spellsuggest).

require("language.@types")
require("language.spell.@types")

local fn = vim.fn
local job = require("language.util.job")
local putil = require("language.spell.providers.util")
local project = require("language.spell.providers.project_config")
local guard = require("language.spell.providers.cspell_guard")
local notify = require("lib.nvim.notify").create("[language.spell]")

local M = {}

M.name = "cspell"
M.supports = { buffer = false, cwd = true, grammar = false }

---@see LanguageSpellProvider
---@return boolean
function M.available()
  return require("language.util.installed")("cspell")
end

---@internal
---The byte column of `word`: cspell counts UTF-16 units, so every umlaut in front of the word moves its column.
---@param line string|nil
---@param col integer
---@param word string
---@return integer
local function byte_col(line, col, word)
  if not line or line:sub(col, col + #word - 1) == word then
    return col
  end
  local ok, byte = pcall(vim.str_byteindex, line, "utf-16", col - 1, false)
  if ok and line:sub(byte + 1, byte + #word) == word then
    return byte + 1
  end
  return col
end

---Parse cspell lint output into issues. Public for testing.
---@param out string
---@param base string|nil
---@return LanguageSpellIssue[]
function M.parse(out, base)
  ---@type LanguageSpellIssue[]
  local issues = {}
  local line_at = putil.line_reader()
  for line in out:gmatch("[^\r\n]+") do
    -- "path:line:col - Unknown word (word)"
    local path, lnum, col, word = line:match("^(.-):(%d+):(%d+)%s*%-%s*Unknown word%s*%((.-)%)")
    if path and word then
      local abs = putil.resolve_path(path, base)
      local c = byte_col(line_at(abs, tonumber(lnum) or 1), tonumber(col) or 1, word)
      ---@type LanguageSpellIssue
      local issue = {
        bufnr = putil.bufnr_for(abs),
        path = abs,
        lnum = tonumber(lnum) or 1,
        col = c,
        end_col = c + #word,
        word = word,
        kind = "spell",
        source = "cspell",
      }
      issues[#issues + 1] = issue
    end
  end
  return issues
end

---Start cspell and deliver its findings.
---@param argv string[]
---@param base string|nil
---@param env table<string, string>|nil
---@param cb fun(issues: LanguageSpellIssue[])
---@return Language.Job
local function run(argv, base, env, cb)
  return job.run(argv, {
    cwd = base,
    env = env,
    timeout_ms = 30000,
    on_done = function(ok, out, err)
      -- cspell exits non-zero when it finds issues (see header), so exit
      -- code alone can't tell a real failure apart from a normal "found
      -- something" run. But a real failure (timeout, the process never
      -- starting, a crash) also leaves stdout empty -- and an empty result
      -- from *that* is indistinguishable from a genuinely clean tree
      -- (ERR-11) unless it's reported here.
      if not ok and out == "" then
        notify.warn(
          ("cspell: scan produced no output (%s); results may be incomplete"):format(
            err ~= "" and err or "unknown failure"
          )
        )
      end
      cb(M.parse(out or "", base))
    end,
  })
end

---Async scan of a cwd/path scope.
---@param scope LanguageScope
---@param cfg LanguageSpellCfg
---@param cb fun(issues: LanguageSpellIssue[])
---@return Language.Job|nil
function M.scan_async(scope, cfg, cb)
  if not M.available() then
    cb({})
    return nil
  end

  local trusted = project.trusted(cfg)
  local argv = { "cspell", "lint", "**", "--no-color", "--no-summary", "--no-progress" }
  local base ---@type string|nil
  local from, below = { fn.getcwd() }, nil ---@type string[], string|nil
  if scope.kind == "path" and scope.path and fn.isdirectory(scope.path) == 0 then
    argv[3] = scope.path
    from[2] =
      vim.fs.dirname(vim.fs.normalize(fn.fnamemodify(scope.path, ":p"), { expand_env = false }))
  else
    base = scope.kind == "path" and scope.path or fn.getcwd()
    below = vim.fs.normalize(fn.fnamemodify(base, ":p"), { expand_env = false })
    from = { below }
  end

  if trusted then
    return run(argv, base, nil, cb)
  end
  vim.list_extend(argv, guard.ARGS)

  ---@type Language.Job|nil
  local current
  local cancelled = false
  local looking = guard.check(from, below, function(path, why)
    if path then
      notify.warn(
        ("cspell not started because of %s: %s; spell.providers.trust_project_config = true lets it run"):format(
          fn.fnamemodify(path, ":~"),
          why
        )
      )
      cb({})
      return
    end
    -- Asks cspell itself not to run code from the configuration; versions up to 10.7.0 pass over the variable, and
    -- the matching command line option would make them fail (see `cspell_guard`).
    current = run(argv, base, { CSPELL_TRUST_LEVEL = "zero" }, cb)
    if cancelled and current then
      current.cancel()
    end
  end)
  return {
    cancel = function()
      cancelled = true
      looking.cancel()
      if current then
        current.cancel()
      end
    end,
  }
end

return M
