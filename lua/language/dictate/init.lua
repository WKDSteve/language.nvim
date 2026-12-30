---@module 'language.dictate'
---@brief Speak into the buffer: a toggle that records, transcribes and inserts.
---@description
---   idle --toggle--> recording --toggle or time limit--> transcribing --> (improving) --> idle
---
--- `cancel` leads back to idle from everywhere. One dictation at a time.
---
--- The microphone is ffmpeg (`language.dictate.recorder`), the speech engine is a local Whisper through
--- media.nvim, and the second mode sends the text through ai.nvim. Both plugins are asked for before the
--- recording starts, so that nobody speaks for nothing.
---
--- The text goes where the cursor was at the start, also when it has moved on. The recording is deleted in
--- every outcome, and media.nvim is told to cache nothing.

local M = {}

---@type fun(): LanguageDictateCfg
local function config()
  return require("language.config").get().dictate
end

---@return table
local function notify()
  return require("lib.nvim.notify").create("[language.dictate]")
end

local GROUP = "language_dictate"
local NAMESPACE = "language_dictate"

---@alias LanguageDictateState "idle"|"recording"|"transcribing"|"improving"

---@class LanguageDictation
---@field state LanguageDictateState
---@field ai boolean
---@field file string
---@field bufnr integer
---@field mark integer
---@field since integer         when the recording started, in ms
---@field recorder LanguageRecorder|nil
---@field job { cancel: fun() }|nil
---@field progress table|nil

---@type LanguageDictation|nil
local current = nil

---@return LanguageDictateState
function M.state()
  return current and current.state or "idle"
end

---For a statusline: "" while nothing runs.
---@return string
function M.status()
  if not current then
    return ""
  elseif current.state == "recording" then
    local seconds = math.floor((vim.uv.now() - current.since) / 1000)
    return ("REC %d:%02d"):format(math.floor(seconds / 60), seconds % 60)
  end
  return current.state
end

---Where recordings lie until they are transcribed.
---@return string
local function folder()
  return vim.fs.normalize(vim.fn.stdpath("state")) .. "/language/dictate"
end

---@internal
---Delete what an editor that crashed left behind. A recording of another running one is younger.
---@param dir string
local function sweep(dir)
  local oldest = os.time() - 2 * config().max_seconds - 3600
  for name in vim.fs.dir(dir) do
    local path = dir .. "/" .. name
    local stat = name:match("%.wav$") and vim.uv.fs_stat(path)
    if stat and stat.mtime.sec < oldest then
      vim.uv.fs_unlink(path)
    end
  end
end

---@internal
---Say what is going on, for as long as it goes on.
---@param d LanguageDictation
---@param text string
local function show(d, text)
  if not d.progress then
    local ok, progress = pcall(function()
      return require("lib.nvim.progress").create({ title = "[language.dictate]" })
    end)
    d.progress = ok and progress or nil
  end
  if d.progress then
    d.progress:update({ text = text })
  else
    notify().info(text) -- a microphone is never open without a word
  end
  vim.cmd.redrawstatus({ bang = true, mods = { emsg_silent = true } })
end

---@internal
---Back to idle: nothing of the dictation stays, whatever it was doing.
---@param d LanguageDictation
---@param text string  what the indicator says last
local function finish(d, text)
  if current == d then
    current = nil
  end
  if d.recorder then
    d.recorder.kill()
  end
  if d.job then
    pcall(d.job.cancel)
  end
  vim.uv.fs_unlink(d.file)
  if vim.api.nvim_buf_is_valid(d.bufnr) then
    local ns = vim.api.nvim_create_namespace(NAMESPACE)
    pcall(vim.api.nvim_buf_del_extmark, d.bufnr, ns, d.mark)
  end
  pcall(vim.api.nvim_del_augroup_by_name, GROUP)
  if d.progress then
    d.progress:finish(text)
  end
  vim.cmd.redrawstatus({ bang = true, mods = { emsg_silent = true } })
end

---@internal
---Put the text where the dictation started, with a blank to the words around it.
---@param d LanguageDictation
---@param text string
---@return string|nil why  it could not be put there
local function insert(d, text)
  if not vim.api.nvim_buf_is_loaded(d.bufnr) then
    return "the buffer is gone"
  elseif not vim.bo[d.bufnr].modifiable then
    return "the buffer is not modifiable"
  end
  local ns = vim.api.nvim_create_namespace(NAMESPACE)
  local pos = vim.api.nvim_buf_get_extmark_by_id(d.bufnr, ns, d.mark, {})
  if not pos[1] then
    return "the place is gone"
  end
  local line = vim.api.nvim_buf_get_lines(d.bufnr, pos[1], pos[1] + 1, false)[1] or ""
  local col = math.min(pos[2], #line)
  if line:sub(1, col):find("[^%s%(%[{\"']$") then
    text = " " .. text
  end
  if line:sub(col + 1):find("^[%w\128-\255]") then
    text = text .. " "
  end
  local ok, err = pcall(
    vim.api.nvim_buf_set_text,
    d.bufnr,
    pos[1],
    col,
    pos[1],
    col,
    vim.split(text, "\n", { plain = true })
  )
  return not ok and tostring(err) or nil
end

---@internal
---@param d LanguageDictation
---@param text string
local function deliver(d, text)
  local why = insert(d, text)
  if why then
    vim.fn.setreg('"', text)
    finish(d, "not inserted")
    notify().warn(("%s, the text is in the unnamed register (p puts it)"):format(why))
    return
  end
  finish(d, "inserted")
end

---@internal
---Second mode: ai.nvim makes written text of the spoken one. What it cannot do leaves the words as they were said.
---@param d LanguageDictation
---@param text string
local function improve(d, text)
  d.state = "improving"
  show(d, "ai.nvim works on the text (:Dictate! gives up)")
  local answered = false
  local function answer(ok, res)
    if answered or current ~= d then
      return
    end
    answered = true
    local better = ok and type(res) == "table" and vim.trim(res.text or "") or ""
    if better == "" then
      local why = type(res) == "table" and res.message
        or not ok and tostring(res)
        or "no text came back"
      notify().warn(("ai.nvim: %s -- inserted as it was said"):format(why or "it failed"))
      better = text
    end
    deliver(d, better)
  end
  local cfg = config()
  local ok, err = pcall(function()
    require("ai").ask({
      prompt = text,
      system = cfg.ai.prompt,
      provider = cfg.ai.provider,
      model = cfg.ai.model,
    }, vim.schedule_wrap(answer))
  end)
  if not ok then
    answer(false, err)
  end
end

---@internal
---@param d LanguageDictation
local function transcribe(d)
  d.state = "transcribing"
  show(d, "transcribing (:Dictate! gives up)")
  local cfg = config()
  local ok, job = pcall(function()
    return require("media").transcribe(d.file, {
      cache = false,
      task = "transcribe",
      lang = cfg.lang,
      model = cfg.model,
      engine = cfg.engine,
    }, function(transcript, err)
      if current ~= d then
        return
      end
      d.job = nil
      if not transcript then
        finish(d, "failed")
        notify().error("not transcribed: " .. tostring(err))
        return
      end
      local text = vim.trim((transcript.text or ""):gsub("\r", ""))
      if text == "" then
        finish(d, "nothing heard")
        notify().info("nothing was said, or nothing was heard")
      elseif d.ai then
        improve(d, text)
      else
        deliver(d, text)
      end
    end)
  end)
  if not ok then
    finish(d, "failed")
    notify().error("not transcribed: " .. tostring(job))
  elseif current == d and d.state == "transcribing" then
    d.job = job
  end
end

---What keeps a dictation from starting, nil when nothing does.
---@param ai boolean
---@return string|nil
function M.blocked(ai)
  local cfg = config()
  if type(cfg.input) ~= "table" or #cfg.input == 0 then
    return "no microphone is set: `dictate.input` in setup(), see :checkhealth language"
  elseif not require("language.util.installed")(cfg.ffmpeg) then
    return cfg.ffmpeg .. " is not installed"
  end
  local ok, media = pcall(require, "media")
  if not ok or type(media.transcribe) ~= "function" then
    return "it needs media.nvim, which turns speech into text"
  elseif type(media.transcribe_available) == "function" and not media.transcribe_available() then
    return "media.nvim has no speech engine (see :checkhealth media)"
  end
  if ai then
    local ok_ai, ai_mod = pcall(require, "ai")
    if not ok_ai or type(ai_mod.ask) ~= "function" then
      return "`:Dictate ai` needs ai.nvim"
    end
  end
  return nil
end

---@internal
---@param ai boolean
local function start(ai)
  local bufnr = vim.api.nvim_get_current_buf()
  local why = M.blocked(ai)
  if not why and not vim.bo[bufnr].modifiable then
    why = "the buffer is not modifiable"
  end
  if why then
    notify().warn("no dictation: " .. why)
    return
  end

  local dir = folder()
  vim.fn.mkdir(dir, "p", "0700")
  sweep(dir)
  local file = ("%s/%d-%d.wav"):format(dir, vim.uv.os_getpid(), vim.uv.hrtime())

  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  local line = vim.api.nvim_get_current_line()
  if not vim.api.nvim_get_mode().mode:find("^[iR]") and col < #line then
    -- behind the character under the cursor, like "a"
    col = col + #vim.fn.strcharpart(line:sub(col + 1), 0, 1)
  end
  ---@type LanguageDictation
  local d = {
    state = "recording",
    ai = ai,
    file = file,
    bufnr = bufnr,
    mark = vim.api.nvim_buf_set_extmark(
      bufnr,
      vim.api.nvim_create_namespace(NAMESPACE),
      row - 1,
      math.min(col, #line),
      {}
    ),
    since = vim.uv.now(),
  }
  current = d
  local err
  d.recorder, err = require("language.dictate.recorder").start(file, config(), function(ok, failure)
    if current ~= d then
      return
    end
    d.recorder = nil
    if not ok or not vim.uv.fs_stat(file) then
      finish(d, "failed")
      notify().error("not recorded: " .. (failure or "ffmpeg wrote no file"))
      return
    end
    transcribe(d)
  end)
  if not d.recorder then
    finish(d, "failed")
    notify().error("not recorded: " .. tostring(err))
    return
  end
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = vim.api.nvim_create_augroup(GROUP, { clear = true }),
    desc = "[language] End a dictation and delete its recording",
    callback = M.cancel,
  })
  show(d, "recording (:Dictate ends it, :Dictate! throws it away)")
end

---Start a dictation, or end the recording and have it transcribed.
---@param opts? { ai?: boolean }  `ai`: let ai.nvim work on the text (default `dictate.ai.enable`); counts at the start
function M.toggle(opts)
  if not current then
    local ai = opts and opts.ai
    if ai == nil then
      ai = config().ai.enable
    end
    start(ai == true)
  elseif current.state == "recording" and current.recorder then
    show(current, "ending the recording")
    current.recorder.stop()
  else
    notify().info(("still %s (:Dictate! gives up)"):format(current.state))
  end
end

---Give up, whatever is going on: nothing is inserted and the recording is deleted.
function M.cancel()
  if current then
    finish(current, "given up")
  end
end

return M
