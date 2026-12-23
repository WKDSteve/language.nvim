---@module 'language.integrations.media'
---@brief Offer to translate a transcript that media.nvim has just written.
---@description
--- media.nvim says `User MediaTranscriptWritten` with `{ path }` (the media file) after it wrote the
--- `<path>.transcript.md` sidecar. This listens for that name and nothing else: no `require` of
--- media.nvim, and without it the event never fires, so language.nvim alone stays as it was.
---
--- It only **offers**. A translation sends the text to an engine (the default one is a web service), so
--- it is never started from here: the offer is one message that names the command to run,
---
---   `:Translate <lang> path=<file>.transcript.md`
---
--- with `translate.default_target` as the language (English when none is set); a path with a blank in it is
--- offered as the equivalent `:lua require("language").translate(...)` call, since a command line is split at
--- blanks. Transcripts written in a
--- burst (a folder of recordings) are folded into one message after a short quiet moment, so a batch is
--- one notice, not fifty, and nothing here runs a scan or blocks the editor.
---
--- `media = false` in `setup()` leaves the listener out.

local M = {}

local GROUP = "language_media_transcript"
---Suffix of the sidecar media.nvim writes (`media.output.sidecar`): appended to the full file name.
local SUFFIX = ".transcript.md"
---How long the burst has to stay quiet before the message is said, in ms.
M.QUIET_MS = 250

---@type string[]
local queued = {}
---@type uv.uv_timer_t|nil
local timer = nil

---The language the offered command names.
---@return string
function M.target()
  local ok, config = pcall(require, "language.config")
  local t = ok and config.get().translate and config.get().translate.default_target
  if type(t) == "string" and t ~= "" then
    return t
  end
  return "EN"
end

---The command line that translates a transcript. `:Translate` reads its arguments split at blanks, so a
---path with one is offered as the Lua call, which takes the path as it is.
---@param sidecar string
---@return string
function M.command(sidecar)
  if sidecar:find("%s") then
    return (':lua require("language").translate(%q, { scope = { kind = "path", path = %q } })'):format(
      M.target(),
      sidecar
    )
  end
  return (":Translate %s path=%s"):format(M.target(), sidecar)
end

---Say the offer for everything queued, once.
local function flush()
  local list = queued
  queued = {}
  if timer then
    timer:stop()
    timer:close()
    timer = nil
  end
  if #list == 0 then
    return
  end
  local notify = require("lib.nvim.notify").create("[language.translate]")
  if #list == 1 then
    notify.info(("Transcript written: %s\nTranslate it: %s"):format(list[1], M.command(list[1])))
  else
    notify.info(
      ("%d transcripts written (the last: %s)\nTranslate one: %s"):format(
        #list,
        list[#list],
        M.command(list[#list])
      )
    )
  end
end

---A transcript was written for `path`: queue the offer. Nothing is translated.
---@param path string  The media file (`data.path` of the event).
function M.offer(path)
  if type(path) ~= "string" or path == "" then
    return
  end
  local sidecar = path .. SUFFIX
  local uv = vim.uv or vim.loop
  if not uv.fs_stat(sidecar) then
    return
  end
  queued[#queued + 1] = sidecar
  if timer then
    timer:stop()
  else
    timer = uv.new_timer()
  end
  timer:start(
    M.QUIET_MS,
    0,
    vim.schedule_wrap(function()
      flush()
    end)
  )
end

---Listen to `User MediaTranscriptWritten`. Safe to call again.
function M.register()
  local group = vim.api.nvim_create_augroup(GROUP, { clear = true })
  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = "MediaTranscriptWritten",
    desc = "[language] Offer to translate a transcript media.nvim wrote",
    callback = function(ev)
      local data = type(ev.data) == "table" and ev.data or {}
      M.offer(data.path)
    end,
  })
end

---Stop listening and drop an offer that is still waiting.
function M.unregister()
  pcall(vim.api.nvim_del_augroup_by_name, GROUP)
  queued = {}
  if timer then
    timer:stop()
    timer:close()
    timer = nil
  end
end

return M
