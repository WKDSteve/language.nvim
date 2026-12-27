---@module 'language.spell.providers.cspell_guard'
---@brief Whether the cspell command line tool could run code from the configuration of a project.
---@description
--- The command line tool runs a JavaScript/TypeScript configuration, and loads the code a plain one names (`import`,
--- `reporters`, Yarn PnP). It looks for configuration from every checked file upwards, so the folders below the
--- project's and the ones up to the root are looked at. Anything that cannot be judged counts as code.
---
--- A plain configuration also names dictionaries and other paths. cspell fetches one that is a web address, puts
--- environment variables into it, and opens one on another machine, so these keep it from starting as well.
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
local UNCLEAR =
  "it may load code or reach another machine (import, reporters, PnP, an address or variable in a path)"

---Keys of a configuration whose strings are text, never a path. Every other string is judged as one.
local TEXT_KEYS = {}
for _, key in ipairs({
  "$schema",
  "description",
  "name",
  "words",
  "ignoreWords",
  "flagWords",
  "userWords",
  "suggestWords",
  "ignoreRegExpList",
  "includeRegExpList",
  "pattern",
}) do
  TEXT_KEYS[key] = true
end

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

---Could `value`, taken as a path, lead off this machine or hold a variable? Web and file addresses (the slashes after
---the scheme are optional), two slashes of either kind at the start (a network share under Windows) or after a dot,
---and control characters, which an address drops.
---@param value string
---@return boolean
local function is_remote(value)
  return value:find("${", 1, true) ~= nil
    or value:find("%c") ~= nil
    or value:find("^%s*%a[%w+.-]+:") ~= nil
    or value:find("^%s*[/\\][/\\]") ~= nil
    or value:find("%.[/\\][/\\]") ~= nil
end

---Decoded JSON: are its keys and paths harmless, at any depth?
---@param tbl table
---@param dir string
---@param seen table<string, true>
---@param text boolean|nil  below a key that holds text
---@return boolean
local function table_is_clear(tbl, dir, seen, text)
  for key, value in pairs(tbl) do
    local is_text = text or TEXT_KEYS[key] == true
    if key == "import" then
      if not is_off(value) and not imports_are_clear(value, dir, seen) then
        return false
      end
    elseif key == "reporters" or key == "usePnP" or key == "pnpFiles" then
      if not is_off(value) then
        return false
      end
    elseif type(value) == "table" then
      if not table_is_clear(value, dir, seen, is_text) then
        return false
      end
    elseif type(value) == "string" and not is_text and is_remote(value) then
      return false
    end
  end
  return true
end

---JSON with comments and trailing commas as plain JSON, or nil when it is not well formed.
---@param text string
---@return string|nil
local function plain_json(text)
  if text:find("\226\128[\168\169]") then
    return nil -- line ends for JavaScript, not for others
  end
  local out, i = {}, 1
  while i <= #text do
    local two, c = text:sub(i, i + 1), text:sub(i, i)
    if c == '"' then
      local stop = i + 1
      while stop <= #text and text:sub(stop, stop) ~= '"' do
        stop = stop + (text:sub(stop, stop) == "\\" and 2 or 1)
      end
      out[#out + 1] = text:sub(i, stop)
      i = stop + 1
    elseif two == "//" then
      i = text:find("[\r\n]", i) or #text + 1
    elseif two == "/*" then
      local _, stop = text:find("*/", i + 2, true)
      if not stop then
        return nil
      end
      i = stop + 1
    elseif c:find("%s") then
      i = i + 1
    else
      if (c == "}" or c == "]") and out[#out] == "," then
        out[#out] = nil
      end
      out[#out + 1] = c
      i = i + 1
    end
  end
  return table.concat(out)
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

---Text that is not decoded here (YAML, TOML): an `import` in one of the usual forms is judged; what is left must not
---hold any of the words, nor what `is_remote` looks for, nor a spelling that could hide one.
---@param text string
---@param dir string
---@param seen table<string, true>
---@return boolean
local function text_is_clear(text, dir, seen)
  text = text:gsub("\r\n", "\n")
  -- Escapes only count in double quotes; which line is inside of them is not told apart.
  if text:find('"', 1, true) and text:find("\\", 1, true) then
    return false
  end
  if text:find("!!", 1, true) or text:find("[%z\r]") or text:find("%S *\t") then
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
    elseif
      not lines[i]:find("^%s*#")
      and not lines[i]:find("^[\"']?%$schema[\"']?%s*[:=]%s*[\"']?https://[%w._/-]+[\"']?%s*$")
    then
      rest[#rest + 1] = lines[i]
    end
    i = last + 1
  end
  local left = "\n" .. table.concat(rest, "\n")
  if
    left:find("${", 1, true)
    or left:find("%a[%w+.-]+:%S")
    or left:find("[%s\"'=%[,{(][/\\][/\\]")
    or left:find("[\"']:[/\\][/\\]")
    or left:find("%.[/\\][/\\]")
  then
    return false
  end
  for _, word in ipairs({ "import", "reporters", "usePnP", "pnpFiles" }) do
    if left:find("%f[%w]" .. word .. "%f[%W]") then
      return false
    end
  end
  return true
end

---`vim.fs.normalize` without its expansion: these are names read from the disk, and a folder called `$HOME` is that
---folder, not the home folder.
---@param path string
---@return string
local function normalize(path)
  return (vim.fs.normalize(path, { expand_env = false }))
end

---Why the configuration file `path` must not be handed to cspell, or nil.
---@param path string
---@param seen table<string, true>
---@return string|nil
function inspect(path, seen)
  path = normalize(path)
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
  -- cspell takes UTF-16 as well, with or without a byte order mark. Every ASCII letter holds a zero byte there, so a
  -- word that is looked for below would not be found.
  if not text or text:find("%z") then
    return UNREADABLE
  end

  local dir = vim.fs.dirname(path)
  local json = ext(path):find("^json") ~= nil
  local ok, decoded = false, nil
  if json then
    text = text:gsub("^\239\187\191", "")
    ok, decoded = pcall(vim.json.decode, text)
    if not ok then
      local plain = plain_json(text)
      if plain then
        ok, decoded = pcall(vim.json.decode, plain)
      end
    end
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
  if json then
    clear = ok and type(decoded) == "table" and table_is_clear(decoded, dir, seen)
  else
    clear = text_is_clear(text, dir, seen)
  end
  return not clear and UNCLEAR or nil
end

---Look at every folder from `dir` up to the root.
---@param dir string
---@param seen table<string, true>
---@param been table<string, true>  folders that were looked at already
---@return string|nil path, string|nil why
local function look_up(dir, seen, been)
  local at = dir ---@type string|nil
  while at and not been[at] do
    been[at] = true
    for _, names in ipairs({ project.CSPELL_CODE, project.CSPELL_DATA, { "package.json" } }) do
      for _, name in ipairs(project.possible(at, names)) do
        coroutine.yield()
        local path = project.join(at, name)
        local stat = uv.fs_lstat(path)
        if stat and stat.type ~= "directory" then
          local why = inspect(path, seen)
          if why then
            return path, why
          end
        end
      end
    end
    at = project.above(at)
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
      coroutine.yield()
      local path = project.join(at, name)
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
  return project.in_steps(
    function()
      local seen, been = {}, {}
      for _, dir in ipairs(from) do
        -- cspell sees the real path of the folder it is started in.
        for _, at in ipairs({ dir, uv.fs_realpath(dir) }) do
          local path, why = look_up(normalize(at), seen, been)
          if path then
            return path, why
          end
        end
      end
      if below then
        return look_down(below, seen)
      end
    end,
    M.STEP_MS,
    function(ok, path, why)
      if ok then
        cb(path, why)
      else
        cb(below or from[1], "looking for its configuration failed: " .. tostring(path))
      end
    end
  )
end

return M
