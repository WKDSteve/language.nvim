---@module 'language.spell.providers.cspell_guard'
---@brief Whether the cspell command line tool could run code from the configuration of a project.
---@description
--- The command line tool runs a JavaScript/TypeScript configuration, and loads the code a plain one names (`import`,
--- `reporters`, Yarn PnP). It looks for configuration from every checked file upwards, so the folders below the
--- project's and the ones up to the root are looked at. Anything that cannot be judged counts as code.
---
--- This stands in for a trust switch of cspell itself. No release up to 10.7.0 has an effective one
--- (`CSPELL_TRUST_LEVEL`); the guard may give way only for versions where it is shown to work in the release.

local uv = vim.uv
local project = require("language.spell.providers.project_config")

local M = {}

---@internal
---How deep below the project folders are looked at, and how many entries in all; a larger tree is not judged.
---@type integer
M.MAX_DEPTH = 20
---@type integer
M.MAX_ENTRIES = 200000
---@internal
---How long one step may keep the editor busy (ms).
---@type integer
M.STEP_MS = 10

local MAX_BYTES = 1024 * 1024
---Folders cspell is told to leave out as well (see `M.ARGS`).
local SKIP = { [".git"] = true, ["node_modules"] = true }
---The arguments that go with this check. cspell by itself leaves out only the topmost node_modules, and a plain
---configuration can turn on a cache file and say where it is written.
M.ARGS = { "--exclude=**/node_modules/**", "--exclude=**/.git/**", "--no-cache" }

local DATA = { json = true, jsonc = true, yaml = true, yml = true, toml = true }
local CODE = { js = true, mjs = true, cjs = true, ts = true, mts = true, cts = true }

local RUNS = "cspell would run it"
local UNREADABLE = "it cannot be read"
local UNCLEAR = "it may load code (import, reporters or PnP)"

---@param path string
---@return string
local function ext(path)
  return (path:match("%.([^./\\]+)$") or ""):lower()
end

---@param name string
---@return boolean
local function is_config_name(name)
  local lower = name:lower()
  if lower == "package.json" then
    return true
  end
  local plain = lower:match("^%.?cspell%.([^.]+)$")
  local long = lower:match("^%.?cspell%.config%.([^.]+)$")
  return DATA[plain or ""] or DATA[long or ""] or CODE[long or ""] or false
end

local inspect

---Whether `ref` names a plain configuration file next to the importing one, and that one is harmless. A package name
---or a path without "./" can lead anywhere.
---@param ref any
---@param dir string
---@param seen table<string, true>
---@return boolean
local function import_is_clear(ref, dir, seen)
  if type(ref) ~= "string" or not ref:find("^%.%.?/[%w@._/ -]+$") or not DATA[ext(ref)] then
    return false
  end
  return inspect(dir .. "/" .. ref, seen) == nil
end

---@param value any
---@param dir string
---@param seen table<string, true>
---@return boolean
local function imports_are_clear(value, dir, seen)
  if type(value) ~= "table" then
    value = { value }
  end
  for _, ref in pairs(value) do
    if not import_is_clear(ref, dir, seen) then
      return false
    end
  end
  return true
end

---@param value any
---@return boolean
local function is_off(value)
  return value == nil
    or value == vim.NIL
    or value == false
    or (type(value) == "table" and next(value) == nil)
end

---Decoded JSON: are its keys harmless, at any depth?
---@param tbl table
---@param dir string
---@param seen table<string, true>
---@return boolean
local function table_is_clear(tbl, dir, seen)
  for key, value in pairs(tbl) do
    if key == "import" then
      if not is_off(value) and not imports_are_clear(value, dir, seen) then
        return false
      end
    elseif key == "reporters" or key == "usePnP" or key == "pnpFiles" then
      if not is_off(value) then
        return false
      end
    elseif type(value) == "table" and not table_is_clear(value, dir, seen) then
      return false
    end
  end
  return true
end

---The next line after `i` that is neither empty nor a comment.
---@param lines string[]
---@param i integer
---@return string|nil
local function next_line(lines, i)
  for n = i + 1, #lines do
    if lines[n]:find("%S") and not lines[n]:find("^%s*#") then
      return lines[n]
    end
  end
end

---@param line string|nil
---@return boolean  true as well at the end of the text
local function is_key_line(line)
  return line == nil or (line .. " "):find("^%s*[\"']?%w+[\"']?%s*:%s") ~= nil
end

---Text that is not decoded here (YAML, TOML, JSON with comments): an `import` in one of the usual forms is judged;
---what is left must not hold any of the words, nor a spelling that could hide one.
---@param text string
---@param dir string
---@param seen table<string, true>
---@return boolean
local function text_is_clear(text, dir, seen)
  text = text:gsub("\r\n", "\n")
  if text:find("\\[uUx\n]") or text:find("!!", 1, true) or text:find("[%z\r]") then
    return false
  end
  local lines = vim.split(text, "\n", { plain = true })
  local rest = {}
  local i = 1
  while i <= #lines do
    local value = lines[i]:match("^%s*[\"']?import[\"']?%s*[:=]%s*(.-)%s*$")
    local last = i
    local items ---@type string[]|nil
    local open_end = true -- the next line could still belong to the last item
    if value == "" then
      items = {}
      while lines[last + 1] and lines[last + 1]:find("^%s*%-%s") do
        last = last + 1
        items[#items + 1] = lines[last]:match("^%s*%-%s+(.-)%s*$")
      end
      items = #items > 0 and items or nil
    elseif value and value:sub(1, 1) == "[" then
      while not value:find("]", 1, true) and lines[last + 1] do
        last = last + 1
        value = value .. " " .. vim.trim(lines[last])
      end
      local inner = value:match("^%[([^%]]*)%]%s*,?$")
      open_end = false
      items = inner and vim.split(vim.trim(inner), "%s*,%s*", { trimempty = true })
    elseif value then
      items = { (value:gsub(",$", "")) }
    end
    if items then
      for n, item in ipairs(items) do
        items[n] = item:match('^"([^"]*)"$') or item:match("^'([^']*)'$") or item
      end
      if open_end and not is_key_line(next_line(lines, last)) then
        return false
      end
      if not imports_are_clear(items, dir, seen) then
        return false
      end
    elseif not lines[i]:find("^%s*#") then
      rest[#rest + 1] = lines[i]
    end
    i = last + 1
  end
  local left = table.concat(rest, "\n")
  for _, word in ipairs({ "import", "reporters", "usePnP", "pnpFiles" }) do
    if left:find("%f[%w]" .. word .. "%f[%W]") then
      return false
    end
  end
  return true
end

---Why the configuration file `path` must not be handed to cspell, or nil.
---@param path string
---@param seen table<string, true>
---@return string|nil
function inspect(path, seen)
  path = vim.fs.normalize(path)
  if CODE[ext(path)] then
    return RUNS
  end
  local real = uv.fs_realpath(path)
  local stat = real and uv.fs_stat(real)
  if not real or not stat or stat.type ~= "file" or stat.size > MAX_BYTES then
    return UNREADABLE
  end
  if not DATA[ext(real)] then
    return UNCLEAR -- a link to something else
  end
  -- By the path it is read under: the same file linked into another folder imports other files.
  if seen[path] then
    return nil
  end
  seen[path] = true
  local file = io.open(real, "rb")
  local text = file and file:read("*a")
  if file then
    file:close()
  end
  if not text then
    return UNREADABLE
  end

  local dir = vim.fs.dirname(path)
  local json = ext(path):find("^json") ~= nil
  local ok, decoded = false, nil
  if json then
    ok, decoded = pcall(vim.json.decode, text)
  end
  if vim.fs.basename(path):lower() == "package.json" then
    if ok and type(decoded) == "table" then
      decoded = type(decoded.cspell) == "table" and decoded.cspell or {}
    elseif not text:find("cspell", 1, true) and not text:find("\\u", 1, true) then
      return nil
    else
      return UNREADABLE
    end
  end
  local clear
  if ok and type(decoded) == "table" then
    clear = table_is_clear(decoded, dir, seen)
  else
    clear = text_is_clear(text, dir, seen)
  end
  return not clear and UNCLEAR or nil
end

---Look at every folder from `dir` up to the root.
---@param dir string
---@param seen table<string, true>
---@return string|nil path, string|nil why
local function look_up(dir, seen)
  local at = dir
  while at do
    for _, names in ipairs({ project.CSPELL_CODE, project.CSPELL_DATA, { "package.json" } }) do
      for _, name in ipairs(names) do
        local path = vim.fs.joinpath(at, name)
        local stat = uv.fs_lstat(path)
        if stat and stat.type ~= "directory" then
          local why = inspect(path, seen)
          if why then
            return path, why
          end
        end
      end
    end
    local up = vim.fs.dirname(at)
    at = up ~= at and up or nil
    coroutine.yield()
  end
end

---@class Language.CspellGuardLinks  the real folders that were entered on the way to a folder
---@field real string
---@field up Language.CspellGuardLinks|nil

---@param links Language.CspellGuardLinks|nil
---@param real string
---@return boolean
local function entered(links, real)
  while links do
    if links.real == real then
      return true
    end
    links = links.up
  end
  return false
end

---Look at every folder below `dir`, links to folders included.
---@param dir string
---@param seen table<string, true>
---@return string|nil path, string|nil why
local function look_down(dir, seen)
  local todo, entries = { { dir, 0, { real = uv.fs_realpath(dir) or dir } } }, 0
  while #todo > 0 do
    local at, depth, links = unpack(table.remove(todo))
    local scan = uv.fs_scandir(at) -- nil: cspell cannot list the folder either
    while scan do
      local name, kind = uv.fs_scandir_next(scan)
      if not name then
        break
      end
      entries = entries + 1
      local path = vim.fs.joinpath(at, name)
      local way = links
      if kind ~= "file" and kind ~= "directory" then
        local target = uv.fs_stat(path)
        kind = target and target.type or kind
        if kind == "directory" then
          local real = uv.fs_realpath(path) or path
          kind = entered(links, real) and "loop" or kind
          way = { real = real, up = links }
        end
      end
      if kind == "directory" then
        if not SKIP[name] then
          if depth >= M.MAX_DEPTH then
            return path, "the folders are nested too deeply to look through"
          end
          todo[#todo + 1] = { path, depth + 1, way }
        end
      elseif kind ~= "loop" and is_config_name(name) then
        local why = inspect(path, seen)
        if why then
          return path, why
        end
      end
    end
    if entries > M.MAX_ENTRIES then
      return dir, "it holds too many files to look through"
    end
    coroutine.yield()
  end
end

---Look for a configuration that lets cspell run code. `cb` gets the path and the reason, or nothing.
---@param from string[]     absolute folders to look upwards from
---@param below string|nil  absolute folder to look downwards from
---@param cb fun(path: string|nil, why: string|nil)
---@return Language.Job
function M.check(from, below, cb)
  local cancelled = false
  local walk = coroutine.create(function()
    local seen = {}
    for _, dir in ipairs(from) do
      -- cspell sees the real path of the folder it is started in.
      for _, at in ipairs({ dir, uv.fs_realpath(dir) }) do
        local path, why = look_up(vim.fs.normalize(at), seen)
        if path then
          return path, why
        end
      end
    end
    if below then
      return look_down(below, seen)
    end
  end)
  local function step()
    if cancelled then
      return
    end
    local started = uv.hrtime()
    repeat
      local ok, path, why = coroutine.resume(walk)
      if not ok then
        cb(below or from[1], "looking for its configuration failed: " .. tostring(path))
        return
      elseif coroutine.status(walk) == "dead" then
        cb(path, why)
        return
      end
    until uv.hrtime() - started > M.STEP_MS * 1e6
    vim.defer_fn(step, 1)
  end
  step()
  return {
    cancel = function()
      cancelled = true
    end,
  }
end

return M
