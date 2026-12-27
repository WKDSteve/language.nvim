---@module 'language.translate.files'
---@brief Multi-file translation for cwd/path scopes.
---@description
--- Gathers translatable files under a directory, lets the user pick several via
--- the kit multi-select chooser (<Tab> to toggle), then translates each file
--- sequentially (progress feedback) and writes the result according to the
--- output mode:
---   "suffix"  → sibling file  name.<TARGET>.ext  (default; asks before it
---               overwrites one that exists; leaves out those with unsaved
---               changes in a buffer)
---   "replace" → overwrite the file in place (asks for confirmation first;
---               leaves out files with unsaved changes in a buffer)
---   "buffers" → open each translation in a scratch buffer (no disk write)
---
--- Note: `--nocode` and per-range code-skipping apply to buffer/selection
--- translation only; whole files are translated as one block here, except
--- subtitle files (`.srt`, `.vtt`), where only the cue text is sent.

require("language.@types")
require("language.translate.@types")

local api = vim.api
local fn = vim.fn

local notify = require("lib.nvim.notify").create("[language.translate]")
local write_atomic = require("lib.nvim.fs.write.atomic")
local dir_entries = require("language.util.dir")

local M = {}

---Directory names never descended into.
---@type table<string, true>
local IGNORE_DIR = {
  [".git"] = true,
  node_modules = true,
  [".venv"] = true,
  venv = true,
  dist = true,
  build = true,
  target = true,
  [".cache"] = true,
  ["__pycache__"] = true,
}

---@internal
---@return LanguageTranslateCfg
local function cfg()
  return require("language.config").get().translate
end

---Gather translatable files (by extension + size) under `dir`. Public for
---testing.
---
---A walk that fails partway (permissions, a vanishing entry, …) would
---otherwise yield a silently truncated file list indistinguishable from
---"this is every matching file" (ERR-11) -- same failure already fixed in
---spell/providers/native.lua's `gather_tree_files`, same fix here.
---@param dir string
---@param c LanguageTranslateCfg
---@return { rel: string, abs: string }[]
function M.gather(dir, c)
  local exts = {}
  for _, e in ipairs((c.files and c.files.extensions) or {}) do
    exts[e:lower()] = true
  end
  local max_bytes = ((c.files and c.files.max_kb) or 512) * 1024

  ---@type { rel: string, abs: string }[]
  local out = {}
  local ok, err = pcall(function()
    for name, typ in
      dir_entries(dir, {
        depth = 24,
        -- never enter an ignored folder: walking node_modules/.git and dropping the entries
        -- afterwards cost 600 ms on a 7 000-file vault (measured 2026-11-17)
        skip = function(sub)
          return not IGNORE_DIR[sub:match("[^/]+$") or sub]
        end,
      })
    do
      if typ == "file" then
        local skip = false
        for seg in name:gmatch("[^/\\]+") do
          if IGNORE_DIR[seg] then
            skip = true
            break
          end
        end
        local ext = name:match("%.([^.\\/]+)$")
        if not skip and ext and exts[ext:lower()] then
          local abs = fn.fnamemodify(dir .. "/" .. name, ":p")
          local sz = fn.getfsize(abs)
          if sz >= 0 and sz <= max_bytes then
            out[#out + 1] = { rel = name:gsub("\\", "/"), abs = abs }
          end
        end
      end
    end
  end)
  if not ok then
    notify.warn(
      ("directory walk under %s stopped early (%s); the file list may be incomplete"):format(
        dir,
        tostring(err)
      )
    )
  end
  table.sort(out, function(a, b)
    return a.rel < b.rel
  end)
  return out
end

---@internal
---Sibling path with the target language inserted before the extension.
---@param abs string
---@param target string
---@return string
local function suffix_path(abs, target)
  local dir = fn.fnamemodify(abs, ":h")
  local stem = fn.fnamemodify(abs, ":t:r")
  local ext = fn.fnamemodify(abs, ":e")
  return dir .. "/" .. stem .. "." .. target .. (ext ~= "" and ("." .. ext) or "")
end

local BOM = "\239\187\191"

---@internal
---What `readfile()` leaves out of the lines of a file: a byte order mark, CRLF line ends, a missing last line end.
---@param path string
---@return { bom: boolean, eol: string, last: boolean }
local function format_of(path)
  local fd = io.open(path, "rb")
  local data = fd and fd:read("*a") or ""
  if fd then
    fd:close()
  end
  return {
    bom = data:sub(1, 3) == BOM,
    eol = data:match("^[^\n]*\r\n") and "\r\n" or "\n",
    last = data == "" or data:sub(-1) == "\n",
  }
end

---@internal
---Write `lines` in the format of the file they are a translation of.
---@param path string
---@param lines string[]
---@param format { bom: boolean, eol: string, last: boolean }
---@return boolean ok
local function write_lines(path, lines, format)
  local data = (format.bom and BOM or "")
    .. table.concat(lines, format.eol)
    .. ((format.last and #lines > 0) and format.eol or "")
  local stat = vim.uv.fs_stat(path)
  -- The rename of an atomic write would replace a write-protected file, too.
  if stat and not vim.uv.fs_access(path, "W") then
    return false
  end
  -- Old or new content, never half of it: the original has no other copy in `replace` mode. A rename would part a
  -- hard-linked file from its other names, so that one is written in place.
  if not stat or stat.nlink <= 1 then
    local ok, err = write_atomic(path, data, { tag = "language-tmp" })
    -- Windows refuses the rename while a program has the file open; writing into it still works.
    if ok or not tostring(err):find("^rename failed") then
      return ok
    end
  end
  local fd = io.open(path, "wb")
  if not fd then
    return false
  end
  local wrote = fd:write(data)
  local closed = fd:close()
  return (wrote and closed) and true or false
end

---@internal
---Whether an open buffer of exactly this file has unsaved changes. Not `bufnr(path)`: that takes the name as a
---pattern and answers with the buffer of `a.md.bak` for `a.md`.
---@param path string
---@return boolean
local function has_unsaved_buffer(path)
  local function key(name)
    name = vim.fs.normalize(name)
    return fn.has("win32") == 1 and name:lower() or name
  end
  local want, real = key(path), vim.uv.fs_realpath(path)
  for _, b in ipairs(api.nvim_list_bufs()) do
    local bo = vim.bo[b]
    if bo.modified and (bo.buftype == "" or bo.buftype == "acwrite") then
      local name = api.nvim_buf_get_name(b)
      -- the second comparison: the same file under another name (a link)
      if name ~= "" and (key(name) == want or (real and vim.uv.fs_realpath(name) == real)) then
        return true
      end
    end
  end
  return false
end

---@internal
---Deliver one file's translation according to `mode`.
---@param mode string
---@param abs string
---@param original string[]  content read before the request was sent; used to
---                           detect a concurrent edit in `replace` mode
---@param result string[]
---@param target string
---@param agreed table<string, true>|nil  the existing siblings that may be overwritten; nil: all
---@return string|nil written_path, integer|nil bufnr, string|nil err
local function deliver(mode, abs, original, result, target, agreed)
  if mode == "buffers" then
    local buf = api.nvim_create_buf(true, false)
    api.nvim_buf_set_lines(buf, 0, -1, false, result)
    pcall(api.nvim_buf_set_name, buf, suffix_path(abs, target))
    local ft = vim.filetype.match({ filename = abs })
    if ft then
      vim.bo[buf].filetype = ft
    end
    return nil, buf, nil
  elseif mode == "replace" then
    -- Re-verify against the current on-disk content immediately before
    -- overwriting: the request was a network round trip, so the file may
    -- have changed on disk since `original` was read for it.
    local ok_read, current = pcall(fn.readfile, abs)
    if not ok_read or type(current) ~= "table" then
      return nil, nil, "cannot re-read before write: " .. abs
    end
    if #current ~= #original or table.concat(current, "\n") ~= table.concat(original, "\n") then
      return nil, nil, "skipped, file changed on disk during translation: " .. abs
    end
    if not write_lines(abs, result, format_of(abs)) then
      return nil, nil, "failed to write " .. abs
    end
    return abs, nil, nil
  else -- suffix
    local dst = suffix_path(abs, target)
    -- Not there when the user was asked, so nobody agreed to lose it.
    if agreed and not agreed[dst] and vim.uv.fs_stat(dst) then
      return nil, nil, "skipped, file exists and was not part of the question: " .. dst
    end
    if not write_lines(dst, result, format_of(abs)) then
      return nil, nil, "failed to write " .. dst
    end
    return dst, nil, nil
  end
end

---@internal
---Whether every byte of `line` belongs to a UTF-8 character.
---@param line string
---@return boolean
local function is_utf8(line)
  local rest = line
    :gsub("[\194-\223][\128-\191]", "")
    :gsub("[\224-\239][\128-\191][\128-\191]", "")
    :gsub("[\240-\244][\128-\191][\128-\191][\128-\191]", "")
  return rest:find("[\128-\255]") == nil
end

---@internal
---Why a file is not translated as `mode` asks, or nil. `lines` come from `readfile()`, which gives a NUL byte as a
---line break inside a line: UTF-16 (and a binary file) would go to the engine as garbage. Another encoding would be
---overwritten with what the engine made of the unknown bytes, so it is left out where the original is replaced.
---@param lines string[]
---@param mode string
---@return string|nil reason
local function not_text(lines, mode)
  local first = (lines[1] or ""):sub(1, 2)
  if first == "\255\254" or first == "\254\255" then
    return "not UTF-8 text (UTF-16)"
  end
  for _, line in ipairs(lines) do
    if line:find("\n", 1, true) then
      return "not UTF-8 text (UTF-16 or a binary file)"
    end
    if mode == "replace" and not is_utf8(line) then
      return "not UTF-8 text, its characters would be lost"
    end
  end
  return nil
end

---Translate the picked files sequentially, then finish. Public for testing.
---@param provider LanguageTranslateProvider
---@param picked { rel: string, abs: string }[]
---@param target string
---@param mode string
---@param on_done fun()|nil
---@param agreed table<string, true>|nil  suffix mode: the existing siblings that may be overwritten; nil: all
---@param asked Language.Translate.Asked|nil  where the first translated buffer is shown; default the current window
---@return nil
function M.process(provider, picked, target, mode, on_done, agreed, asked)
  asked = asked or { win = api.nvim_get_current_win(), buf = api.nvim_get_current_buf() }
  local prog = require("lib.nvim.progress").create({ title = "[language]" })
  local c = cfg()
  local i = 0
  local done_count = 0
  local first_buf_shown = false
  local unsaved = {} ---@type string[]  files left out because of unsaved changes

  ---Leave the current file out if writing its translation would clash with unsaved changes in a buffer.
  ---@return boolean
  local function left_out()
    if mode == "buffers" then
      return false
    end
    local replace = mode == "replace"
    local dst = replace and picked[i].abs or suffix_path(picked[i].abs, target)
    if not has_unsaved_buffer(dst) then
      return false
    end
    unsaved[#unsaved + 1] = replace and picked[i].rel or fn.fnamemodify(dst, ":~:.")
    return true
  end

  local function step()
    i = i + 1
    if i > #picked then
      prog:finish(("translated %d/%d file(s) → %s"):format(done_count, #picked, target))
      if #unsaved > 0 then
        notify.warn(
          ("%d file(s) not written, unsaved changes in an open buffer: %s"):format(
            #unsaved,
            table.concat(unsaved, ", ")
          )
        )
      end
      if on_done then
        on_done()
      end
      return
    end
    prog:update({ text = "translating " .. picked[i].rel, current = i, total = #picked })

    if left_out() then
      vim.schedule(step)
      return
    end

    local ok, lines = pcall(fn.readfile, picked[i].abs)
    if not ok or type(lines) ~= "table" then
      notify.error(("cannot read %s, skipped"):format(picked[i].rel))
      vim.schedule(step)
      return
    end
    local reason = not_text(lines, mode)
    if reason then
      notify.warn(("%s is %s, skipped"):format(picked[i].rel, reason))
      vim.schedule(step)
      return
    end

    -- One file's failure -- including a provider that throws -- fails that file
    -- only: the progress display still advances and the rest keep running.
    local settled = false
    local function on_result(ok2, result)
      if settled then
        return
      end
      settled = true
      if ok2 and type(result) == "table" then
        -- Again right before the write: the buffer may have been edited while the engine worked.
        if left_out() then
          vim.schedule(step)
          return
        end
        local written, buf, derr = deliver(mode, picked[i].abs, lines, result, target, agreed)
        if derr then
          notify.error(("translate write failed: %s (%s)"):format(picked[i].rel, derr))
        else
          done_count = done_count + 1
          if mode == "buffers" and buf and not first_buf_shown then
            -- Show the first translated buffer; the rest stay listed.
            require("language.translate.output").show(buf, "buffer", asked)
            first_buf_shown = true
          end
          require("language.translate.history").record({
            input = { picked[i].rel },
            output = written and { written } or result,
            target = target,
          })
        end
      else
        notify.error(("translate failed: %s (%s)"):format(picked[i].rel, tostring(result)))
      end
      vim.schedule(step)
    end

    local kind = require("language.translate.subtitle").detect(picked[i].abs, nil, lines)
    local started, thrown
    if kind then
      started, thrown = pcall(
        require("language.translate.subtitle").translate,
        provider,
        lines,
        kind,
        target,
        c,
        function(ok3, result, info)
          if ok3 and info and info.kept > 0 then
            notify.warn(
              ("%s: %d subtitle cue(s) kept in the source language (the engine broke a tag)"):format(
                picked[i].rel,
                info.kept
              )
            )
          end
          on_result(ok3, result)
        end
      )
    else
      started, thrown = pcall(provider.translate, lines, target, nil, c, on_result)
    end
    if not started then
      on_result(false, thrown)
    end
  end

  step()
end

---Map a `cwd`/`path` scope to what `M.run` translates: the directory to
---pick files from, or the one file to translate. A path that is neither an
---existing directory nor a readable file yields `nil` and the reason, so the
---caller can say so instead of guessing.
---@param scope LanguageScope
---@return { dir?: string, file?: string }|nil target, string|nil err
function M.target(scope)
  if scope.kind == "cwd" then
    return { dir = fn.getcwd() }
  end
  local path = scope.path
  if type(path) ~= "string" or path == "" then
    return nil, "path= needs a file or directory"
  end
  if fn.isdirectory(path) == 1 then
    return { dir = path }
  end
  if fn.filereadable(path) == 1 then
    return { file = path }
  end
  return nil, "no such file or directory: " .. path
end

---How many existing files the question names before it only counts the rest.
local MAX_NAMES = 5

---@internal
---Ask once whether files may be overwritten. Without a UI there is nobody to ask: refused.
---@param question string
---@param what string  the files, for the message of a refusal
---@return boolean
local function may_overwrite(question, what)
  if #api.nvim_list_uis() == 0 then
    notify.warn(
      ("not overwritten, nothing translated: %s (to overwrite: :Translate --force, :TranslateReplace!, Lua: force = true)"):format(
        what
      )
    )
    return false
  end
  if fn.confirm(question, "&Yes\n&No", 2) ~= 1 then
    notify.info("cancelled")
    return false
  end
  return true
end

---@internal
---Translate `picked`, after one question if that overwrites files.
---@param provider LanguageTranslateProvider
---@param picked { rel: string, abs: string }[]
---@param target string
---@param mode string
---@param force boolean|nil  overwrite without the question
---@param asked Language.Translate.Asked
---@return nil
local function start(provider, picked, target, mode, force, asked)
  if force or mode == "buffers" then
    M.process(provider, picked, target, mode, nil, nil, asked)
    return
  end

  if mode == "replace" then
    local what = #picked == 1 and fn.fnamemodify(picked[1].abs, ":t")
      or ("%d file(s)"):format(#picked)
    if
      may_overwrite(("Overwrite %s in place with the %s translation?"):format(what, target), what)
    then
      M.process(provider, picked, target, mode)
    end
    return
  end

  ---@type table<string, true>, string[]
  local agreed, names = {}, {}
  for _, f in ipairs(picked) do
    local dst = suffix_path(f.abs, target)
    -- One with unsaved changes is left out by `process`: nothing to ask about.
    if vim.uv.fs_stat(dst) and not has_unsaved_buffer(dst) then
      agreed[dst] = true
      names[#names + 1] = fn.fnamemodify(dst, ":~:.")
    end
  end
  if #names > 0 then
    local what = table.concat(names, ", ", 1, math.min(#names, MAX_NAMES))
    if #names > MAX_NAMES then
      what = ("%s and %d more"):format(what, #names - MAX_NAMES)
    end
    local question = ("%d of %d translation(s) exist already: %s\nOverwrite?"):format(
      #names,
      #picked,
      what
    )
    if not may_overwrite(question, what) then
      return
    end
  end
  M.process(provider, picked, target, mode, nil, agreed)
end

---Run multi-file translation under `opts.dir`, or translate the one file
---`opts.file` the same way without a picker. Existing files are overwritten
---only after a question, or with `opts.force`.
---@param target string
---@param opts { dir?: string, file?: string, mode?: string, force?: boolean }
---@return nil
function M.run(target, opts)
  if type(target) ~= "string" or target == "" then
    notify.warn("Please specify a target language, e.g. :Translate DE cwd")
    return
  end
  local asked = { win = api.nvim_get_current_win(), buf = api.nvim_get_current_buf() }
  local c = cfg()
  local provider, err = require("language.translate.providers.registry").resolve(c)
  if not provider then
    notify.error(err or "no translate engine available")
    return
  end

  if opts.file then
    local abs = fn.fnamemodify(opts.file, ":p")
    if fn.filereadable(abs) ~= 1 then
      notify.error("no such file: " .. opts.file)
      return
    end
    local fmode = opts.mode or (c.files and c.files.output) or "suffix"
    local one = { { rel = fn.fnamemodify(abs, ":~:."), abs = abs } }
    start(provider, one, target, fmode, opts.force, asked)
    return
  end

  local dir = fn.fnamemodify(opts.dir or fn.getcwd(), ":p")
  local files = M.gather(dir, c)
  if #files == 0 then
    notify.info("No translatable files under " .. dir)
    return
  end

  local mode = opts.mode or (c.files and c.files.output) or "suffix"

  local items = {}
  for idx, f in ipairs(files) do
    items[idx] = f.rel
  end

  require("ui.kit").select({
    items = items,
    multi = true,
    title = ("Translate → %s  (<Tab> select, <CR> confirm) [%s]"):format(target, mode),
    on_select = function(_, idxs)
      ---@type { rel: string, abs: string }[]
      local picked = {}
      for _, i in ipairs(idxs or {}) do
        if files[i] then
          picked[#picked + 1] = files[i]
        end
      end
      if #picked == 0 then
        return
      end
      start(provider, picked, target, mode, opts.force, asked)
    end,
  })
end

return M
