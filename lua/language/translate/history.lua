---@module 'language.translate.history'
---@brief Recent-translation history (in-memory ring, optional persistence).
---@description
--- Records successful translations so they can be recalled via a picker. Newest
--- first, capped at `translate.history.max`. When `translate.history.persist` is
--- set, the ring is loaded on first use and saved to a JSON file after each
--- record. Idea from vim-translator's query history.

local json = require("lib.nvim.fs.json")
local notify = require("lib.nvim.notify").create("[language.translate]")

local M = {}

---@class Language.TranslateHistoryEntry
---@field input  string[]  -- source lines
---@field output string[]  -- translated lines
---@field target string    -- target language
---@field time?  integer   -- os.time(); stamped by `record` when the caller omits it

---@type Language.TranslateHistoryEntry[]|nil  -- newest first
local ring = nil

---The last write failed: the ring holds entries that the file has not.
local unsaved = false

---@internal
---@return LanguageTranslateCfg
local function cfg()
  return require("language.config").get().translate
end

---@internal
---@return { enable: boolean, max: integer, persist: boolean, file: string }
local function hcfg()
  return cfg().history or { enable = false, max = 50, persist = false, file = "" }
end

---@internal
---The entries of a decoded history file that can be used (a hand-edited or half-written file may hold anything).
---@param decoded table
---@return Language.TranslateHistoryEntry[]
local function usable(decoded)
  local function lines(v)
    if v == nil then
      return true
    end
    if type(v) ~= "table" then
      return false
    end
    for _, line in ipairs(v) do
      if type(line) ~= "string" then
        return false
      end
    end
    return true
  end
  local out = {}
  for _, e in ipairs(decoded) do
    if type(e) == "table" and lines(e.input) and e.output ~= nil and lines(e.output) then
      out[#out + 1] = e
    end
  end
  return out
end

---@internal
---A list in which every entry can be used: the next save writes only the usable ones, so anything else has to be
---copied aside first.
---@param raw string
---@return boolean
local function is_history(raw)
  local decoded = require("lib.nvim.json").decode((raw:gsub("^\239\187\191", "")))
  return type(decoded) == "table" and vim.islist(decoded) and #usable(decoded) == #decoded
end

--- The ring was built without what the file holds, because the file could not be read. Nothing is written until it
--- has been read and merged in.
local blind = false

---@internal
---@param file string
---@return Language.TranslateHistoryEntry[]|nil entries
---@return boolean unread  the file is there but cannot be read
local function read_disk(file)
  local stat, _, code = (vim.uv or vim.loop).fs_stat(file)
  if not stat then
    return nil, code ~= "ENOENT"
  end
  local decoded, err = json.read(file)
  if type(decoded) == "table" then
    return usable(decoded), false
  end
  return nil, tostring(err):find("^read failed") ~= nil
end

---@internal
---@param e Language.TranslateHistoryEntry
---@return string
local function entry_key(e)
  return table.concat(e.input or {}, "\n") .. "\0" .. tostring(e.target)
end

---@internal
--- Whether `path` may be written again: `lib.nvim.fs.may_replace`, which first copies a file that does not decode
--- beside itself and says no whenever there is doubt. A lib.nvim without it copies nothing, so only a missing, empty
--- or decodable file may be written then; anything else stays as it is.
---@param path string
---@param decodes fun(raw: string): boolean  whether these bytes are a file of this kind
---@return boolean safe
---@return string|nil backup  # set when the file was broken: the file that now holds its bytes
---@return string|nil err  # set when it may not be written
local function may_replace(path, decodes)
  local found, may_replace_lib = pcall(require, "lib.nvim.fs.may_replace")
  if found then
    return may_replace_lib(path, decodes)
  end
  local uv = vim.uv or vim.loop
  local stat, stat_err, code = uv.fs_stat(path)
  if not stat then
    -- a link that leads nowhere answers ENOENT too
    local link, _, link_code = uv.fs_lstat(path)
    if code == "ENOENT" and not link and link_code == "ENOENT" then
      return true
    end
    return false, nil, tostring(stat_err)
  end
  if stat.type ~= "file" then
    return false, nil, "not a file: " .. path
  end
  local fh, open_err = io.open(path, "rb")
  if not fh then
    return false, nil, tostring(open_err)
  end
  local raw, read_err = fh:read("*a")
  fh:close()
  if not raw then
    return false, nil, tostring(read_err)
  end
  if #raw < stat.size then
    return false, nil, ("short read: %d of %d bytes of %s"):format(#raw, stat.size, path)
  end
  if raw == "" then
    return true
  end
  local ran, decoded = pcall(decodes, raw)
  if not ran then
    return false, nil, "decodes failed: " .. tostring(decoded)
  end
  if decoded == true then
    return true
  end
  return false, nil, "lib.nvim.fs.may_replace is missing, update lib.nvim"
end

---@internal
---Load persisted history into the ring (once).
---
---A decode failure on an existing file is not the same situation as no
---file at all: `record()` always rewrites the WHOLE file via `save`, so
---falling straight through to an empty ring here would let the very next
---`record()` silently replace a corrupt-but-recoverable file with a fresh
---one-entry history. The raw bytes are backed up once so that never loses
---the prior content without a trace.
---@return Language.TranslateHistoryEntry[]
local function ensure_loaded()
  if ring then
    return ring
  end
  ring = {}
  blind = false
  local h = hcfg()
  if h.persist and h.file and vim.fn.filereadable(h.file) == 1 then
    local decoded, read_error = json.read(h.file)
    blind = decoded == nil and tostring(read_error):find("^read failed") ~= nil
    if type(decoded) == "table" then
      ring = usable(decoded)
    else
      local _, backup, kerr = may_replace(h.file, is_history)
      if backup then
        notify.warn(("translation history is corrupt, backed up to %s"):format(backup))
      elseif kerr then
        notify.warn(("translation history is not readable and is not overwritten: %s"):format(kerr))
      end
    end
  elseif h.persist and h.file and h.file ~= "" then
    local _, unread = read_disk(h.file)
    blind = unread
  end
  return ring
end

---@internal
---Persist the ring to disk (best-effort) when enabled.
---@param entries Language.TranslateHistoryEntry[]
---@return nil
local function save(entries)
  local h = hcfg()
  if not (h.persist and h.file and h.file ~= "") then
    return
  end
  -- another Neovim may have left a broken file since it was read: keep its bytes first
  local safe, backup, kerr
  if blind then
    safe, kerr = false, "the file could not be read"
  else
    safe, backup, kerr = may_replace(h.file, is_history)
  end
  if backup then
    notify.warn(("translation history was damaged, backed up to %s"):format(backup))
  end
  if not safe then
    -- memory may not be all there is to the file: read it again before the next write
    blind = true
    unsaved = true
    notify.warn(
      ("translation history not saved, %s stays as it is: %s"):format(h.file, tostring(kerr))
    )
    return
  end
  unsaved = not json.write(h.file, entries)
end

---@internal
---The ring to add an entry to. The whole file is written again, so it is read first: another Neovim may have added
---its own entries (or cleared the list) since this one loaded it.
---@return Language.TranslateHistoryEntry[]
local function current()
  local r = ensure_loaded()
  local h = hcfg()
  if not (h.persist and h.file and h.file ~= "" and (blind or not unsaved)) then
    return r
  end
  local disk, unread = read_disk(h.file)
  if unread then
    blind = true
    return r
  end
  if disk then
    if blind then
      -- what this session recorded meanwhile stays in front of what the file holds
      local seen = {}
      for _, e in ipairs(r) do
        seen[entry_key(e)] = true
      end
      for _, e in ipairs(disk) do
        if not seen[entry_key(e)] then
          r[#r + 1] = e
        end
      end
    else
      r = disk
      ring = r
    end
  end
  blind = false
  return r
end

---Record a successful translation (newest first, capped, deduped by input+target).
---@param entry Language.TranslateHistoryEntry
---@return nil
function M.record(entry)
  local h = hcfg()
  if not h.enable then
    return
  end
  if type(entry) ~= "table" or type(entry.output) ~= "table" or #entry.output == 0 then
    return
  end
  entry.time = entry.time or os.time()

  local r = current()
  -- Drop an existing identical (input,target) so it moves to the front.
  local key = table.concat(entry.input or {}, "\n") .. "\0" .. tostring(entry.target)
  for i = #r, 1, -1 do
    if (table.concat(r[i].input or {}, "\n") .. "\0" .. tostring(r[i].target)) == key then
      table.remove(r, i)
    end
  end
  table.insert(r, 1, entry)

  local max = h.max or 50
  while #r > max do
    table.remove(r)
  end
  save(r)
end

---Return the history entries (newest first).
---@return Language.TranslateHistoryEntry[]
function M.entries()
  return ensure_loaded()
end

---Clear the history (memory + disk).
---@return nil
function M.clear()
  ---@type Language.TranslateHistoryEntry[]
  local cleared = {}
  ring = cleared
  -- clearing is wanted whatever the file holds; an unreadable one is still left alone by `save`
  blind = false
  save(cleared)
end

---One-line label for an entry.
---@param e Language.TranslateHistoryEntry
---@return string
function M.label(e)
  local inp = table.concat(e.input or {}, " "):gsub("%s+", " ")
  local out = table.concat(e.output or {}, " "):gsub("%s+", " ")
  local function clip(s, n)
    -- by character: a cut inside an umlaut leaves a broken byte in the list
    return vim.fn.strchars(s) > n and (vim.fn.strcharpart(s, 0, n - 1) .. "…") or s
  end
  return ("[%s] %s → %s"):format(tostring(e.target), clip(inp, 40), clip(out, 40))
end

---Open a picker over the history; calls `on_choose(entry)` on selection.
---@param on_choose fun(entry: Language.TranslateHistoryEntry)
---@return nil
function M.pick(on_choose)
  local r = M.entries()
  if #r == 0 then
    require("lib.nvim.notify").create("[language.translate]").info("No translation history yet")
    return
  end
  local items = {}
  for i, e in ipairs(r) do
    items[i] = M.label(e)
  end
  require("ui.kit").select({
    items = items,
    title = "Translation history",
    on_select = function(_, idx)
      local e = r[idx]
      if e then
        on_choose(e)
      end
    end,
  })
end

return M
