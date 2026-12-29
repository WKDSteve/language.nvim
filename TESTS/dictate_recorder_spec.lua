-- TESTS/dictate_recorder_spec.lua -- language.dictate.recorder with the real ffmpeg. It records a tone that ffmpeg
-- makes itself (lavfi), never a device. n/a where ffmpeg is not installed.

return function(H)
  if vim.fn.executable("ffmpeg") ~= 1 then
    print("n/a  ffmpeg is not installed")
    return
  end
  local recorder = require("language.dictate.recorder")
  local dir, cleanup = H.fixture("dictate-recorder")

  local ok, err = xpcall(function()
    local result
    local function ended(good, why)
      result = { good, why }
    end
    local function wait()
      vim.wait(10000, function()
        return result ~= nil
      end, 10)
      return result or {}
    end
    ---@param input string[]
    ---@param seconds number
    local function cfg(input, seconds)
      return { ffmpeg = "ffmpeg", input = input, max_seconds = seconds }
    end
    local TONE = { "-re", "-f", "lavfi", "-i", "sine=frequency=440" }

    local wav = dir .. "/tone.wav"
    local rec = assert(recorder.start(wav, cfg(TONE, 60), ended))
    vim.wait(10000, function()
      local stat = vim.uv.fs_stat(wav)
      return stat ~= nil and stat.size > 0
    end, 20)
    local pressed = vim.uv.now()
    rec.stop()
    H.eq(wait()[1], true, "a stopped recording is a good one")
    H.ok(vim.uv.now() - pressed < recorder.STOP_AFTER_MS, "... ffmpeg took the q, nobody killed it")
    H.ok(vim.uv.fs_stat(wav).size > 44, "... there is sound in it")

    result = nil
    assert(recorder.start(wav, cfg(TONE, 0.3), ended))
    H.eq(wait()[1], true, "the time limit ends it like a stop")

    result = nil
    rec = assert(recorder.start(wav, cfg(TONE, 60), ended))
    rec.kill()
    H.eq(vim.uv.fs_unlink(wav), true, "after a kill the file can be deleted")
    vim.wait(200)
    H.eq(result, nil, "... and nobody is called")

    assert(recorder.start(wav, cfg({ "-i", dir .. "/none" }, 5), ended))
    H.eq(wait()[1], false, "a device that is not there")
    H.contains(result[2], "No such file", "... with what ffmpeg says about it")

    local none, why = recorder.start(
      wav,
      { ffmpeg = "zzqqxx-nonexistent-executable-language-nvim", input = {}, max_seconds = 5 },
      ended
    )
    H.eq(none, nil, "no ffmpeg")
    H.ok(why, "... and why")
  end, debug.traceback)
  cleanup()
  if not ok then
    error(err, 0)
  end
end
