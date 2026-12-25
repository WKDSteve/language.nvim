-- TESTS/translate_history_quarantine_spec.lua -- a broken history file is copied aside before it is
-- rewritten, every broken version to a file of its own.

local function write(path, bytes)
  local fh = assert(io.open(path, "wb"))
  fh:write(bytes)
  fh:close()
end

local function read(path)
  local fh = io.open(path, "rb")
  if not fh then
    return nil
  end
  local bytes = fh:read("*a")
  fh:close()
  return bytes
end

---Run `fn` as if lib.nvim were too old to have `fs.quarantine`.
local function without_quarantine(fn)
  local name = "lib.nvim.fs.quarantine"
  local loaded, preload = package.loaded[name], package.preload[name]
  package.loaded[name] = nil
  package.preload[name] = function()
    error("not there")
  end
  local ok, err = pcall(fn)
  package.loaded[name], package.preload[name] = loaded, preload
  assert(ok, err)
end

return function(H)
  local config = require("language.config")
  local dir, cleanup = H.fixture("translate-history-quarantine")
  local path = dir .. "/history.json"

  local function fresh()
    package.loaded["language.translate.history"] = nil
    return require("language.translate.history")
  end
  local function record(history, text)
    history.record({ input = { text }, output = { "x" }, target = "FR" })
  end

  config.setup({ translate = { history = { enable = true, max = 3, persist = true, file = path } } })

  write(path, "{ broken one")
  record(fresh(), "a")
  write(path, "{ broken two")
  record(fresh(), "b")
  H.eq(read(path .. ".corrupt"), "{ broken one", "the first version is still there")
  H.eq(read(path .. ".corrupt.2"), "{ broken two", "and the second one")

  -- broken after this session had loaded it: kept as well
  local history = fresh()
  record(history, "c")
  write(path, "{ broken three")
  record(history, "d")
  H.eq(read(path .. ".corrupt.3"), "{ broken three", "a file broken mid-session is kept too")

  without_quarantine(function()
    write(path, "{ broken four")
    record(fresh(), "e")
    H.eq(read(path), "{ broken four", "without a copy the file stays as it is")
  end)

  -- a file that cannot be read for a while is merged in once it can, not overwritten
  local valid = '[{"input":["old"],"output":["x"],"target":"FR","time":1}]'
  write(path, valid)
  local json = require("lib.nvim.fs.json")
  local real_read, real_open = json.read, io.open
  json.read = function(name)
    if name == path then
      return nil, "read failed: locked"
    end
    return real_read(name)
  end
  -- luacheck: ignore 122
  io.open = function(name, mode)
    if name == path then
      return nil, "Permission denied"
    end
    return real_open(name, mode)
  end
  local locked = fresh()
  local ok, err = pcall(record, locked, "while-locked")
  -- luacheck: ignore 122
  json.read, io.open = real_read, real_open
  assert(ok, err)
  H.eq(read(path), valid, "nothing is written while the file cannot be read")
  record(locked, "after")
  local seen = {}
  for _, e in ipairs(assert(json.read(path))) do
    seen[#seen + 1] = e.input[1]
  end
  H.eq(table.concat(seen, ","), "after,while-locked,old", "the stored entry survives the next save")

  -- entries the next save would drop are copied aside first
  local partly = '[{"input":["y"],"output":["x"],"target":"FR"},"junk"]'
  write(path, partly)
  record(fresh(), "f")
  H.eq(read(path .. ".corrupt.4"), partly, "a partly usable file is kept")

  package.loaded["language.translate.history"] = nil
  config.setup({})
  cleanup()
end
