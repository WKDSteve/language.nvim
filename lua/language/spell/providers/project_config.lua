---@module 'language.spell.providers.project_config'
---@brief Whether a project's own spell checker configuration counts, and what is said when it does not.
---@description
--- The configuration of a checked-out project is somebody else's: codespell takes any of its options from there
--- (also the one that changes files), cspell can run code from it. `spell.providers.trust_project_config` lets it
--- count; without the option the first scan of such a project says once that it does not.

local fn = vim.fn

local M = {}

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
  if fn.has("win32") == 1 and dir:find("^[/\\][/\\][^/\\]+[/\\][^/\\]+[/\\]?$") then
    return nil
  end
  local up = vim.fs.dirname(dir)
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
    for _, name in ipairs(names) do
      if vim.uv.fs_stat(dir .. "/" .. name) then
        return name
      end
    end
  end
end

---@type table<string, { [1]: string, [2]: string }|false>  per folder: live scans ask on every change
local cspell_seen = {}

---The nearest cspell configuration at or above `dir`.
---@param dir string
---@return string|nil dir, string|nil file
function M.cspell_config(dir)
  if cspell_seen[dir] == nil then
    cspell_seen[dir] = false
    local at = dir ---@type string|nil
    while at do
      local file = cspell_file(at)
      if file then
        cspell_seen[dir] = { at, file }
        break
      end
      at = M.above(at)
    end
  end
  local hit = cspell_seen[dir]
  if hit then
    return hit[1], hit[2]
  end
end

return M
