-- TESTS/media_offer_spec.lua -- language.integrations.media: `User MediaTranscriptWritten` (media.nvim wrote
-- a `<file>.transcript.md`) is answered with one message that names the `:Translate` command, and with
-- nothing else. The event is fired by hand: the listener only knows its name, media.nvim need not be
-- installed. Every entry point of a translation is a recorder, so what is pinned is "never started from here".

return function(H)
  -- Put back what this spec creates, also on failure (see H.tracked): the state guard reports a leak.
  H.tracked(function()
    local media = require("language.integrations.media")
    local translate = require("language.translate")
    local config = require("language.config")

    local started = 0
    local real_run, real_files, real_region =
      translate.run, translate.run_files, translate.run_region
    ---@diagnostic disable-next-line: duplicate-set-field
    translate.run = function()
      started = started + 1
    end
    ---@diagnostic disable-next-line: duplicate-set-field
    translate.run_files = function()
      started = started + 1
    end
    ---@diagnostic disable-next-line: duplicate-set-field
    translate.run_region = function()
      started = started + 1
    end

    local notes = {}
    local real_notify = vim.notify
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.notify = function(msg, level)
      notes[#notes + 1] = { tostring(msg), level }
    end

    local dir = vim.fs.normalize(vim.fn.tempname() .. "_media_offer")
    vim.fn.mkdir(dir, "p")
    ---@param name string
    ---@param transcript boolean
    ---@return string media file
    local function media_file(name, transcript)
      local path = dir .. "/" .. name
      vim.fn.writefile({ "x" }, path)
      if transcript then
        vim.fn.writefile({ "[00:00:01] hello" }, path .. ".transcript.md")
      end
      return path
    end

    ---@param data table|nil
    local function written(data)
      vim.api.nvim_exec_autocmds("User", { pattern = "MediaTranscriptWritten", data = data })
    end
    local function quiet()
      vim.wait(media.QUIET_MS + 400, function()
        return false
      end, 20)
    end

    media.register()

    -- no sidecar on disk (a stale event, a failed write): nothing to offer
    written({ path = media_file("none.mp4", false) })
    quiet()
    H.eq(#notes, 0, "no transcript on disk, no offer")

    -- one transcript: one message, with the command, and nothing translated
    local one = media_file("talk.mp4", true)
    written({ path = one })
    H.eq(#notes, 0, "the offer is not said inside the event")
    quiet()
    H.eq(#notes, 1, "one transcript is one message")
    local text = notes[1] and notes[1][1] or ""
    H.ok(text:find(one .. ".transcript.md", 1, true) ~= nil, "it names the transcript: " .. text)
    H.ok(
      text:find(":Translate EN path=" .. one .. ".transcript.md", 1, true) ~= nil,
      "and the command to run, English without a default_target: " .. text
    )
    H.eq(started, 0, "and starts no translation")

    -- the configured language
    config.setup({ translate = { default_target = "DE" } })
    notes = {}
    written({ path = one })
    quiet()
    H.ok(
      (notes[1] and notes[1][1] or ""):find(":Translate DE path=", 1, true) ~= nil,
      "translate.default_target is the language"
    )

    -- a path with a blank cannot go through the command line (split at blanks): the Lua call takes it as it is
    H.eq(
      media.command("/a b/c.mp4.transcript.md"),
      ':lua require("language").translate("DE", { scope = { kind = "path", path = "/a b/c.mp4.transcript.md" } })',
      "a blank in the path offers the Lua call"
    )

    -- a folder of recordings: one message
    notes = {}
    for i = 1, 20 do
      written({ path = media_file("batch" .. i .. ".mp4", true) })
    end
    quiet()
    H.eq(#notes, 1, "twenty transcripts in a burst are one message")
    H.ok(
      (notes[1] and notes[1][1] or ""):find("20 transcripts", 1, true) ~= nil,
      "which counts them"
    )
    H.eq(started, 0, "and still starts no translation")

    -- an event without data does not raise and says nothing
    notes = {}
    H.ok(pcall(written, nil), "an event without data does not raise")
    H.ok(pcall(written, { path = 3 }), "nor one with a path that is no string")
    quiet()
    H.eq(#notes, 0, "and offers nothing")

    -- registering again leaves one listener; unregistering leaves none
    media.register()
    media.register()
    H.eq(
      #vim.api.nvim_get_autocmds({ event = "User", pattern = "MediaTranscriptWritten" }),
      1,
      "one listener"
    )
    written({ path = one })
    media.unregister()
    quiet()
    H.eq(#notes, 0, "unregister drops an offer that still waits")
    written({ path = one })
    quiet()
    H.eq(#notes, 0, "and the event is not heard any more")
    H.eq(
      #vim.api.nvim_get_autocmds({ event = "User", pattern = "MediaTranscriptWritten" }),
      0,
      "no listener left"
    )

    -- setup() wires it, and `media = false` leaves it out
    require("language").setup({
      media = true,
      deps_popup = false,
      hover = false,
      which_key = { enable = false },
    })
    H.eq(
      #vim.api.nvim_get_autocmds({ event = "User", pattern = "MediaTranscriptWritten" }),
      1,
      "setup() listens by default"
    )
    require("language").setup({
      media = false,
      deps_popup = false,
      hover = false,
      which_key = { enable = false },
    })
    H.eq(
      #vim.api.nvim_get_autocmds({ event = "User", pattern = "MediaTranscriptWritten" }),
      0,
      "media = false listens to nothing"
    )

    media.unregister()
    translate.run, translate.run_files, translate.run_region = real_run, real_files, real_region
    vim.notify = real_notify
    vim.fn.delete(dir, "rf")
  end)
end
