---@module 'language.dictate.recorder'
---@brief The microphone: one ffmpeg that writes a WAV until it is told to stop.
---@description
--- Knows ffmpeg and nothing of a buffer or a transcript. `language.dictate` starts it only with an `input` the
--- user has set; there is no default device.

local M = {}

---How long ffmpeg may take to close the file after "q", in ms.
M.STOP_AFTER_MS = 3000

---@class LanguageRecorder
---@field stop fun()  End the recording and keep the file; `on_exit` follows.
---@field kill fun()  End it at once. `on_exit` is not called any more.

---The command line of a recording: 16 kHz mono, which is what the speech engines read.
---@param path string
---@param cfg LanguageDictateCfg
---@return string[]
function M.argv(path, cfg)
  local argv = { cfg.ffmpeg, "-hide_banner", "-nostats", "-loglevel", "error" }
  vim.list_extend(argv, cfg.input or {})
  vim.list_extend(argv, { "-vn", "-ac", "1", "-ar", "16000" })
  -- ffmpeg ends by itself then, as if it had been stopped
  vim.list_extend(argv, { "-t", tostring(cfg.max_seconds), "-y", path })
  return argv
end

---@param path string  the WAV to write
---@param cfg LanguageDictateCfg
---@param on_exit fun(ok: boolean, err: string|nil)  once, on the main loop
---@return LanguageRecorder|nil recorder, string|nil err
function M.start(path, cfg, on_exit)
  local gone, dropped, asked = false, false, false
  local started, proc = pcall(
    vim.system,
    require("language.util.start_argv")(M.argv(path, cfg)),
    { stdin = true, text = true, stdout = false },
    vim.schedule_wrap(function(out)
      gone = true
      if dropped then
        return
      end
      -- a file that ffmpeg had to be ended for is still a recording
      local ok = asked or (out.code == 0 and out.signal == 0)
      local last = vim.trim(out.stderr or ""):match("[^\r\n]*$")
      on_exit(ok, not ok and (last ~= "" and last or "ffmpeg ended with code " .. out.code) or nil)
    end)
  )
  if not started then
    local has_plain, plain = pcall(require, "lib.nvim.cross.executable.plain")
    return nil, (tostring(has_plain and plain(proc) or proc):gsub("^.-:%d+:%s*", ""))
  end

  return {
    stop = function()
      if asked or gone then
        return
      end
      asked = true
      pcall(proc.write, proc, "q")
      vim.defer_fn(function()
        if not gone then
          pcall(proc.kill, proc, "sigterm")
        end
      end, M.STOP_AFTER_MS)
    end,
    kill = function()
      dropped = true
      if not gone then
        pcall(proc.kill, proc, "sigkill")
        -- Windows does not delete a file that is still open
        pcall(proc.wait, proc, 1000)
      end
    end,
  }
end

return M
