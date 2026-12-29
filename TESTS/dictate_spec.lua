-- TESTS/dictate_spec.lua -- language.dictate: the way from the key to the text in the buffer, without a microphone.
-- The recorder is a stand-in that writes a file, `media` and `ai` are tables in package.loaded. The real recorder:
-- dictate_recorder_spec.lua.

return function(H)
  H.tracked(function()
    local dictate = require("language.dictate")
    local recorder = require("language.dictate.recorder")
    local config = require("language.config")

    local dir, cleanup = H.fixture("dictate")
    local real_stdpath, real_start = vim.fn.stdpath, recorder.start
    local real_executable, real_notify = vim.fn.executable, vim.notify
    local real_media, real_ai = package.loaded["media"], package.loaded["ai"]
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.fn.stdpath = function(what)
      return what == "state" and dir or real_stdpath(what)
    end
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.fn.executable = function(name)
      return name == "ffmpeg" and 1 or real_executable(name)
    end
    local said = {}
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.notify = function(msg)
      said[#said + 1] = tostring(msg)
    end
    local function heard(text)
      return table.concat(said, "\n"):find(text, 1, true) ~= nil
    end

    -- The stand-ins: `mic` is the running recording, `run` the running transcription, `asked` the request to ai.nvim.
    local mic, run, asked
    local starts = 0
    ---@diagnostic disable-next-line: duplicate-set-field
    recorder.start = function(path, _, on_exit)
      starts = starts + 1
      vim.fn.writefile({ "RIFF" }, path)
      mic = { path = path, on_exit = on_exit, killed = false }
      return {
        stop = function()
          on_exit(true, nil)
        end,
        kill = function()
          mic.killed = true
        end,
      }
    end
    package.loaded["media"] = {
      transcribe_available = function()
        return true
      end,
      transcribe = function(path, opts, cb)
        run = { path = path, opts = opts, cb = cb, cancelled = false }
        return {
          cancel = function()
            run.cancelled = true
          end,
        }
      end,
    }
    package.loaded["ai"] = {
      ask = function(req, cb)
        asked = { req = req, cb = cb }
      end,
    }

    local function files()
      local n = 0
      for _ in vim.fs.dir(dir .. "/language/dictate") do
        n = n + 1
      end
      return n
    end
    ---@param extra table|nil
    local function setup(extra)
      config.setup({
        dictate = vim.tbl_deep_extend("force", { input = { "-i", "fake" } }, extra or {}),
      })
      said, mic, run, asked = {}, nil, nil, nil
    end
    ---A fresh buffer with the cursor at (1, col).
    local function buffer(line, col)
      vim.cmd("enew!")
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { line, "below" })
      vim.api.nvim_win_set_cursor(0, { 1, col })
      return vim.api.nvim_get_current_buf()
    end
    local function text(buf)
      return table.concat(vim.api.nvim_buf_get_lines(buf or 0, 0, -1, false), "|")
    end
    ---Speak: from the key to the answer of the engine.
    local function speak(words, opts)
      dictate.toggle(opts)
      dictate.toggle()
      run.cb({ text = words }, nil)
    end

    local ok, err = xpcall(function()
      -- nothing set: no process, and it says why
      config.setup({})
      dictate.toggle()
      H.eq(starts, 0, "without an input nothing is recorded")
      H.eq(dictate.state(), "idle", "... and nothing runs")
      H.ok(heard("dictate.input"), "... the option is named")

      -- the way through
      setup({ lang = "de", model = "small" })
      buffer("one two", 2)
      H.eq(dictate.status(), "", "idle: nothing for the statusline")
      dictate.toggle()
      H.eq(dictate.state(), "recording", "the first press records")
      H.eq(dictate.status(), "REC 0:00", "... the statusline shows it")
      vim.api.nvim_win_set_cursor(0, { 2, 3 })
      dictate.toggle()
      H.eq(dictate.state(), "transcribing", "the second one transcribes")
      H.eq(run.path, mic.path, "... the recording")
      H.eq(run.opts.cache, false, "... which is not to be cached")
      H.eq(run.opts.lang .. run.opts.model, "desmall", "... with the options")
      dictate.toggle()
      H.ok(heard("still transcribing"), "a third press starts nothing")
      H.eq(starts, 1, "... one recording at a time")
      run.cb({ text = " hello there\r\n" }, nil)
      H.eq(text(), "one hello there two|below", "inserted where the cursor was, blanks around it")
      H.eq(dictate.state(), "idle", "done")
      H.eq(files(), 0, "the recording is deleted")
      H.eq(mic.killed, false, "a recorder that has ended is not killed")

      -- where exactly
      buffer("", 0)
      speak("hello")
      H.eq(text(), "hello|below", "an empty line")
      buffer("end", 2)
      speak("hello\nworld")
      H.eq(text(), "end hello|world|below", "behind the last character, over two lines")
      buffer("(", 0)
      speak("hello")
      H.eq(text(), "(hello|below", "no blank after a parenthesis")
      buffer("für", 1)
      speak("x")
      H.eq(text(), "fü x r|below", "behind a character of two bytes")

      -- the buffer changed or went away
      local buf = buffer("one", 2)
      dictate.toggle()
      vim.api.nvim_buf_set_lines(buf, 0, 0, false, { "above" })
      vim.cmd("enew!")
      dictate.toggle()
      run.cb({ text = "two" }, nil)
      H.eq(
        text(buf),
        "above|one two|below",
        "into the buffer it was started in, the line has moved"
      )
      buffer("one", 2)
      dictate.toggle()
      dictate.toggle()
      vim.cmd("bwipeout!")
      run.cb({ text = "lost words" }, nil)
      H.eq(vim.fn.getreg('"'), "lost words", "without the buffer the text is in the register")
      H.ok(heard("the buffer is gone"), "... and that is said")
      buffer("one", 2)
      dictate.toggle()
      dictate.toggle()
      vim.bo.modifiable = false
      run.cb({ text = "kept words" }, nil)
      H.eq(vim.fn.getreg('"'), "kept words", "the same when it is not modifiable any more")
      vim.bo.modifiable = true

      -- no text
      setup()
      buffer("one", 2)
      speak("  \n")
      H.eq(text(), "one|below", "nothing heard: nothing inserted")
      H.ok(heard("nothing was said"), "... and that is said")
      dictate.toggle()
      dictate.toggle()
      run.cb(nil, "engine broke")
      H.ok(heard("engine broke"), "an error of the engine is passed on")
      H.eq(dictate.state() .. files(), "idle0", "... and leaves nothing behind")
      dictate.toggle()
      mic.on_exit(false, "no such device")
      H.ok(heard("no such device"), "an error of the recorder, too")
      H.eq(dictate.state() .. files(), "idle0", "... and leaves nothing behind")

      -- the time limit: the recorder ends by itself
      buffer("", 0)
      dictate.toggle()
      mic.on_exit(true, nil)
      H.eq(dictate.state(), "transcribing", "the time limit counts as the second press")

      -- giving up
      dictate.cancel()
      H.eq(run.cancelled, true, "giving up ends the engine")
      run.cb({ text = "late" }, nil)
      H.eq(text(), "|below", "... and a late answer is dropped")
      dictate.toggle()
      dictate.cancel()
      H.eq(mic.killed, true, "giving up ends the recorder")
      H.eq(dictate.state() .. files(), "idle0", "... and deletes the file")
      dictate.toggle()
      vim.api.nvim_exec_autocmds("VimLeavePre", { group = "language_dictate" })
      H.eq(dictate.state() .. files(), "idle0", "so does leaving Neovim")

      -- ai.nvim
      buffer("", 0)
      speak("um hello", { ai = true })
      H.eq(dictate.state(), "improving", "the second mode asks ai.nvim")
      H.eq(asked.req.prompt, "um hello", "... with what was said")
      H.ok(asked.req.system:find("dictated", 1, true), "... and says what it is")
      asked.cb(true, { text = "Hello.\n" })
      vim.wait(1000, function()
        return dictate.state() == "idle"
      end, 5)
      H.eq(text(), "Hello.|below", "the answer is inserted")
      buffer("", 0)
      speak("um hello", { ai = true })
      asked.cb(false, { message = "no key" })
      vim.wait(1000, function()
        return dictate.state() == "idle"
      end, 5)
      H.eq(text(), "um hello|below", "without an answer the words as they were said")
      H.ok(heard("no key"), "... and that is said")
      setup({ ai = { enable = true } })
      buffer("", 0)
      speak("hello")
      H.eq(dictate.state(), "improving", "ai.enable: every dictation")
      dictate.cancel()
      speak("hello", { ai = false })
      H.eq(text(), "hello|below", "... but the one that is asked for as it is")

      -- what is missing is said before anybody speaks
      local before = starts
      package.loaded["ai"] = {}
      dictate.toggle({ ai = true })
      H.ok(heard("needs ai.nvim"), "no ai.nvim")
      package.loaded["media"].transcribe_available = function()
        return false
      end
      dictate.toggle({ ai = false })
      H.ok(heard("no speech engine"), "no engine")
      H.eq(starts, before, "... nothing was recorded")
      package.loaded["media"].transcribe_available = nil

      -- the microphone is never open without a word, also when there is no progress display
      setup()
      local progress = package.loaded["lib.nvim.progress"]
      package.loaded["lib.nvim.progress"] = {}
      local shown = pcall(dictate.toggle)
      package.loaded["lib.nvim.progress"] = progress
      H.ok(shown and heard("recording ("), "without a progress display a message says it")
      dictate.cancel()

      -- a recording that a crash left behind
      setup()
      local old, young = dir .. "/language/dictate/1-1.wav", dir .. "/language/dictate/1-2.wav"
      vim.fn.writefile({ "x" }, old)
      vim.fn.writefile({ "x" }, young)
      vim.uv.fs_utime(old, os.time() - 86400, os.time() - 86400)
      dictate.toggle()
      dictate.cancel()
      H.eq(vim.uv.fs_stat(old), nil, "an old one is deleted at the next start")
      H.ok(vim.uv.fs_stat(young), "a young one can belong to another editor")
      vim.uv.fs_unlink(young)

      -- command and keys
      setup({ keymaps = { toggle = "<F7>", cancel = "<F8>" } })
      require("language.bindings.usrcmds").setup()
      require("language.bindings.keymaps").setup(config.get(), false)
      buffer("", 0)
      vim.cmd("Dictate plain")
      H.eq(dictate.state(), "recording", ":Dictate starts")
      vim.cmd("Dictate!")
      H.eq(dictate.state(), "idle", ":Dictate! gives up")
      vim.fn.maparg("<F7>", "n", false, true).callback()
      H.eq(dictate.state(), "recording", "the key starts")
      vim.fn.maparg("<F8>", "n", false, true).callback()
      H.eq(dictate.state(), "idle", "the other one gives up")
      setup()
      package.loaded["ai"] = {
        ask = function() end,
      }
      vim.cmd("Dictate ai")
      dictate.toggle()
      run.cb({ text = "x" }, nil)
      H.eq(dictate.state(), "improving", ":Dictate ai")
      dictate.cancel()

      -- wrong options
      for _, wrong in ipairs({
        { input = "audio=Mic" },
        { input = { 3 } },
        { max_seconds = 0 },
        { ai = true },
      }) do
        H.eq(pcall(config.setup, { dictate = wrong }), false, "refused: " .. vim.inspect(wrong))
      end

      -- the command line
      setup({ max_seconds = 60 })
      local argv = table.concat(recorder.argv("C:/a b.wav", config.get().dictate), " ")
      H.contains(argv, "-i fake -vn -ac 1 -ar 16000 -t 60 -y C:/a b.wav", "the command line")
    end, debug.traceback)

    dictate.cancel()
    vim.fn.stdpath, recorder.start = real_stdpath, real_start
    vim.fn.executable, vim.notify = real_executable, real_notify
    package.loaded["media"], package.loaded["ai"] = real_media, real_ai
    cleanup()
    if not ok then
      error(err, 0)
    end
  end)
end
