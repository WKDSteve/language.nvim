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
  -- lib.nvim.fs.may_replace holds its own reference to it, so that one has to be loaded anew
  local dependent = "lib.nvim.fs.may_replace"
  local kept = package.loaded[dependent]
  package.loaded[dependent] = nil
  package.preload[name] = function()
    error("not there")
  end
  local ok, err = pcall(fn)
  package.loaded[name], package.preload[name] = loaded, preload
  package.loaded[dependent] = kept
  assert(ok, err)
end

---Run `fn` with `require("lib.nvim.fs.may_replace")` answering `module`, or failing when it is nil (an older
---lib.nvim).
local function with_lib_may_replace(module, fn)
  local name = "lib.nvim.fs.may_replace"
  local loaded, preload = package.loaded[name], package.preload[name]
  package.loaded[name] = nil
  package.preload[name] = function()
    if module then
      return module
    end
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

  -- lib.nvim.fs.may_replace decides whether the file may be written
  local held = '[{"input":["held"],"output":["x"],"target":"FR","time":1}]'
  write(path, held)
  with_lib_may_replace(function()
    return false, nil, "lib says no"
  end, function()
    record(fresh(), "g")
  end)
  H.eq(read(path), held, "lib.nvim.fs.may_replace is asked and obeyed")

  -- an older lib.nvim copies nothing: a broken file stays, a healthy one is saved
  with_lib_may_replace(nil, function()
    write(path, "{ broken five")
    record(fresh(), "h")
    H.eq(read(path), "{ broken five", "a broken file is not replaced without the lib check")
    H.eq(read(path .. ".corrupt.5"), nil, "with no copy made")
    write(path, held)
    record(fresh(), "i")
    H.contains(read(path), '"i"', "a healthy file is still saved")
    -- a refusal for another reason names that reason, not the older lib.nvim
    local again, real_notify, said = fresh(), vim.notify, {}
    record(again, "j")
    local real_stat = vim.uv.fs_stat
    vim.uv.fs_stat = function(p, ...)
      local stat, stat_err, code = real_stat(p, ...)
      if stat and p == path then
        stat.size = stat.size + 1
      end
      return stat, stat_err, code
    end
    vim.notify = function(message)
      said[#said + 1] = tostring(message)
    end
    local ran, why = pcall(record, again, "k")
    vim.uv.fs_stat, vim.notify = real_stat, real_notify
    H.ok(ran, tostring(why))
    H.contains(table.concat(said, " "), "short read", "a short read says so")
  end)

  package.loaded["language.translate.history"] = nil
  config.setup({})
  cleanup()
end
