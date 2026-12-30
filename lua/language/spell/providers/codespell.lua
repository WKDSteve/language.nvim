---@module 'language.spell.providers.codespell'
---@brief Spell scanning via the `codespell` CLI (async).
---@description
--- codespell prints `path:line: typo ==> corrections` (no column; it is looked
--- up in the line). Used for
--- cwd/path scopes when configured. codespell exits non-zero when it finds
--- typos, so the exit code is ignored and stdout is parsed. Common vendor
--- directories are skipped.
---
--- codespell reads the configuration of the folder it is started in, and any
--- of its options can stand there. It is therefore started in an empty folder
--- unless `spell.providers.trust_project_config` is set, and a scan never
--- changes a file either way (see `KEEP_FILES`).

require("language.@types")
require("language.spell.@types")

local fn = vim.fn
local job = require("language.util.job")
local putil = require("language.spell.providers.util")
local project = require("language.spell.providers.project_config")
local notify = require("lib.nvim.notify").create("[language.spell]")

local M = {}

M.name = "codespell"
M.supports = { buffer = false, cwd = true, grammar = false }

---@see LanguageSpellProvider
---@return boolean
function M.available()
  return require("language.util.installed")("codespell")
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

---Nothing on the command line takes back a `write-changes` of a configuration file, but codespell refuses to run with
---it and a `--regex` together. The expression is codespell's own default; the project's does not count.
local KEEP_FILES = { [[--regex=[\w\-'\u2019]+]], "--interactive=0" }
---What codespell says when it refuses.
local REFUSED = "--write-changes cannot be used"

---The file codespell would take its configuration from in `dir`, or nil.
---@param dir string
---@return string|nil
local function config_file(dir)
  if fn.filereadable(dir .. "/.codespellrc") == 1 then
    return ".codespellrc"
  end
  for _, place in ipairs({
    { "setup.cfg", "^%[codespell%]" },
    { "pyproject.toml", "^%s*%[%s*[\"']?tool[\"']?%s*%.%s*[\"']?codespell[\"']?%s*%]" },
  }) do
    local ok, lines = pcall(fn.readfile, dir .. "/" .. place[1])
    for _, line in ipairs(ok and lines or {}) do
      if line:find(place[2]) then
        return place[1]
      end
    end
  end
end

local neutral ---@type string|nil

---An empty folder of this session: codespell finds no configuration there.
---@return string|nil dir nil when it cannot be made
local function neutral_dir()
  neutral = neutral or fn.tempname()
  return pcall(fn.mkdir, neutral, "p") and fn.isdirectory(neutral) == 1 and neutral or nil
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

  -- `home` is the folder whose configuration codespell would read.
  local home, target = fn.getcwd(), nil
  if scope.kind == "path" and scope.path then
    if fn.isdirectory(scope.path) == 1 then
      home = fn.fnamemodify(scope.path, ":p")
    else
      target = fn.fnamemodify(scope.path, ":p")
    end
  end

  ---@type Language.Job
  local handle = { cancel = function() end }

  ---@param with_config boolean
  local function start(with_config)
    local cwd, what = home, target or "."
    local skip = "--skip=.git,node_modules,.venv,dist,build,target,*.lock"
    if not with_config then
      local dir = neutral_dir()
      if not dir then
        notify.warn("codespell: no temporary folder to start it in; not scanned")
        cb({})
        return
      end
      -- The slash at the end: codespell passes over a folder whose last part starts with a dot.
      cwd, what = dir, target or (home:gsub("[/\\]*$", "") .. "/")
    end
    -- The patterns are matched against the whole path, which can have a ".min." above the project.
    if target or with_config or not home:find(".min.", 1, true) then
      skip = skip .. ",*.min.*"
    end
    local argv = { "codespell", what, skip }
    vim.list_extend(argv, with_config and KEEP_FILES or {})

    local current = job.run(argv, {
      cwd = cwd,
      -- Under Windows Python writes to a pipe in the ANSI code page: a path with an umlaut in it names no file then,
      -- and one with a character outside of the page ends codespell.
      env = { PYTHONIOENCODING = "utf-8:surrogateescape" },
      timeout_ms = 20000,
      on_done = function(ok, out, err)
        if with_config and not ok and err:find(REFUSED, 1, true) then
          project.say_once(
            "codespell",
            home,
            ("the configuration in %s asks for changed files (write-changes); scanned without it"):format(
              fn.fnamemodify(home, ":~")
            )
          )
          start(false)
          return
        end
        -- codespell exits non-zero when it finds typos (see header), so exit
        -- code alone can't tell a real failure apart from a normal "found
        -- something" run. But a real failure (timeout, the process never
        -- starting, a crash) also leaves stdout empty -- and an empty result
        -- from *that* is indistinguishable from a genuinely clean tree
        -- (ERR-11) unless it's reported here. An option it does not accept
        -- leaves its usage text there and an "ERROR:" line on stderr.
        if not ok and (out == "" or err:find("^ERROR:") or err:find("\nERROR:", 1, true)) then
          notify.warn(
            ("codespell: scan produced no output (%s); results may be incomplete"):format(
              err ~= "" and err or "unknown failure"
            )
          )
        end
        cb(M.parse(out or "", cwd))
      end,
    })
    handle.cancel = function()
      if current then
        current.cancel()
      end
    end
  end

  local trusted = project.trusted(cfg)
  local file = not trusted and config_file(home)
  if file then
    project.say_unused("codespell", home, file)
  end
  start(trusted)
  return handle
end

return M
