---@module 'language.spell.providers.project_config'
---@brief Whether a project's own spell checker configuration counts, and what is said when it does not.
---@description
--- The configuration of a checked-out project is somebody else's: codespell takes any of its options from there
--- (also the one that changes files), cspell can run code from it. `spell.providers.trust_project_config` lets it
--- count; without the option the first scan of such a project says once that it does not.

local fn = vim.fn
local uv = vim.uv

local M = {}

---@internal
---How long one step of a search may keep the editor busy (ms).
---@type integer
M.STEP_MS = 10

---@type table<string, true>  what was said already in this session
local said = {}

---@param cfg LanguageSpellCfg|nil
---@return boolean
function M.trusted(cfg)
  local providers = cfg and cfg.providers
  return providers ~= nil and providers.trust_project_config == true
end

---Say `msg` about the project in `dir`, once per session, tool and project.
---@param tool string
---@param dir string
---@param msg string
---@return nil
function M.say_once(tool, dir, msg)
  local key = tool .. "\0" .. (vim.uv.fs_realpath(dir) or dir)
  if said[key] then
    return
  end
  said[key] = true
  require("lib.nvim.notify").create("[language.spell]").info(tool .. ": " .. msg)
end

---Say once that the configuration `file` of the project in `dir` is not used.
---@param tool string
---@param dir string
---@param file string
---@return nil
function M.say_unused(tool, dir, file)
  M.say_once(
    tool,
    dir,
    ("%s in %s is not used; spell.providers.trust_project_config = true lets it count"):format(
      file,
      fn.fnamemodify(dir, ":~")
    )
  )
end

---Run `walk` as a coroutine that yields between two looks at the disk, so that a slow drive or a large tree does not
---hold up the editor. What can be done within one step has ended when this returns.
---@param walk fun(): any, any
---@param step_ms integer
---@param on_end fun(ok: boolean, a: any, b: any)  what `walk` returned, or false and the error
---@return Language.Job
function M.in_steps(walk, step_ms, on_end)
  local cancelled = false
  local co = coroutine.create(walk)
  local function step()
    if cancelled then
      return
    end
    local started = uv.hrtime()
    repeat
      local ok, a, b = coroutine.resume(co)
      if not ok or coroutine.status(co) == "dead" then
        on_end(ok, a, b)
        return
      end
    until uv.hrtime() - started > step_ms * 1e6
    vim.defer_fn(step, 1)
  end
  step()
  return {
    cancel = function()
      cancelled = true
    end,
  }
end

---The path of `name` in `dir`. `vim.fs.joinpath` turns the two slashes of a network share into one, and that is a
---path on this machine.
---@param dir string
---@param name string
---@return string
function M.join(dir, name)
  return dir:gsub("/$", "") .. "/" .. name
end

---The folder above `dir`, or nil at the root: of a drive, or of a network share (above it there is only a server, and
---every look at one of those waits for the network).
---@param dir string
---@return string|nil
function M.above(dir)
  local win = fn.has("win32") == 1
  if win and dir:find("^[/\\][/\\][^/\\]+[/\\][^/\\]+[/\\]?$") then
    return nil
  end
  local up = vim.fs.dirname(dir)
  if win and up then
    -- Neovim 0.13 answers a share with a slash at its end, 0.12 without. A drive (`C:/`) keeps its slash.
    up = up:gsub("^(//[^/]+/[^/]+)/$", "%1")
  end
  return up ~= dir and up or nil
end

---The file names cspell looks for in a folder, in its order: the ones it only reads, then the ones it runs.
local CSPELL_DATA, CSPELL_CODE = {}, {}
for _, name in ipairs({ ".cspell", "cspell", ".cSpell", "cSpell" }) do
  for _, prefix in ipairs({ "", ".vscode/", ".config/" }) do
    for _, ext in ipairs({ "json", "jsonc", "yaml", "yml" }) do
      CSPELL_DATA[#CSPELL_DATA + 1] = ("%s%s.%s"):format(prefix, name, ext)
    end
  end
end
for _, prefix in ipairs({ "", ".config/" }) do
  for _, name in ipairs({ "cspell.config", ".cspell.config" }) do
    for _, ext in ipairs({ "json", "jsonc", "yaml", "yml", "toml" }) do
      CSPELL_DATA[#CSPELL_DATA + 1] = ("%s%s.%s"):format(prefix, name, ext)
    end
    for _, ext in ipairs({ "mjs", "cjs", "js", "mts", "ts", "cts" }) do
      CSPELL_CODE[#CSPELL_CODE + 1] = ("%s%s.%s"):format(prefix, name, ext)
    end
  end
end

M.CSPELL_DATA, M.CSPELL_CODE = CSPELL_DATA, CSPELL_CODE

---Those of `names` that can be in `dir`: the ones in a folder of it only when that exists. A look costs milliseconds
---on a network share.
---@param dir string
---@param names string[]
---@return string[]
function M.possible(dir, names)
  local there = {} ---@type table<string, boolean>
  return vim.tbl_filter(function(name)
    local sub = name:match("^(.-)/")
    if sub and there[sub] == nil then
      there[sub] = uv.fs_stat(M.join(dir, sub)) ~= nil
    end
    return not sub or there[sub]
  end, names)
end

---Does the package.json in `dir` hold a cspell configuration?
---@param dir string
---@return boolean
local function in_package_json(dir)
  local ok, lines = pcall(fn.readfile, dir .. "/package.json")
  local decoded, package = pcall(vim.json.decode, ok and table.concat(lines, "\n") or "")
  return decoded and type(package) == "table" and type(package.cspell) == "table"
end

---@param dir string
---@return string|nil file the cspell configuration in `dir`
local function cspell_file(dir)
  if in_package_json(dir) then
    return "package.json"
  end
  for _, names in ipairs({ CSPELL_DATA, CSPELL_CODE }) do
    for _, name in ipairs(M.possible(dir, names)) do
      coroutine.yield()
      if uv.fs_stat(M.join(dir, name)) then
        return name
      end
    end
  end
end

---@type table<string, true>  folders that were looked at: live scans ask on every change
local cspell_asked = {}

---Say once that the nearest cspell configuration at or above `dir` is not used, if there is one.
---@param dir string
---@return nil
function M.say_unused_cspell(dir)
  if cspell_asked[dir] then
    return
  end
  cspell_asked[dir] = true
  M.in_steps(
    function()
      local at = dir ---@type string|nil
      while at do
        local file = cspell_file(at)
        if file then
          return at, file
        end
        at = M.above(at)
      end
    end,
    M.STEP_MS,
    function(ok, at, file)
      if ok and at then
        M.say_unused("cspell", at, file)
      end
    end
  )
end

return M
