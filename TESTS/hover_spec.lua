-- TESTS/hover_spec.lua — language.hover: the word under the cursor, translated
-- into a hover.nvim float.
--
-- No network. The translate provider is stubbed, and so is hover.nvim itself:
-- the point of every assertion here is the wiring and the refusals, not the
-- translation. What cannot be checked without a person is whether the endpoint
-- answers at all -- measured 2026-09-03 it answered HTTP 429, which is exactly
-- why the failure path below has assertions of its own.

return function(H)
  -- Put back what this spec creates, also on failure (see H.tracked): the state guard reports a leak.
  H.tracked(function()
    local config = require("language.config")

    ---@type string[]
    local registered_as = {}
    ---@type table<string, any>
    local contribution = {}

    --- A stand-in for hover.nvim's registry, recording what it was handed.
    local function stub_hover()
      package.loaded["hover.registry"] = {
        register = function(name, contrib)
          registered_as[#registered_as + 1] = name
          contribution = contrib
        end,
        contributors = function()
          local positions, on_request = 0, 0
          for _, entry in ipairs((contribution or {}).positions or {}) do
            positions = positions + 1
            if entry.on_request then
              on_request = on_request + 1
            end
          end
          if positions == 0 then
            return {}
          end
          return { { name = "language.nvim", positions = positions, on_request = on_request } }
        end,
      }
    end

    --- A stand-in for the translate provider chain. `answer` is what its
    --- callback is handed; it fires synchronously, so `vim.wait` returns at once.
    ---@param ok boolean
    ---@param answer any
    local function stub_provider(ok, answer)
      package.loaded["language.translate.providers.registry"] = {
        resolve = function()
          return {
            name = "stub",
            translate = function(_, _, _, _, cb)
              cb(ok, answer)
              return nil
            end,
          }
        end,
      }
    end

    local function reload_hover()
      package.loaded["language.hover"] = nil
      return require("language.hover")
    end

    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "the threshold is deliberate",
      "  42 == 0x1f",
      "ein Wort mit Umlaut: Größe",
    })

    -- The word under the cursor ------------------------------------------------
    local scope = require("language.scope")
    H.eq(scope.cword_at(buf, 1, 4), "threshold", "the word the column lands inside")
    H.eq(scope.cword_at(buf, 1, 0), "the", "and at its first byte")
    H.eq(scope.cword_at(buf, 1, 3), nil, "a space is not in a word")
    H.eq(scope.cword_at(buf, 1, 500), nil, "past the end of the line is not a word")
    H.eq(scope.cword_at(buf, 99, 0), nil, "past the end of the buffer is not a word")

    -- A run with no letter in it is not something to spend a round trip on.
    H.eq(scope.cword_at(buf, 2, 2), nil, "digits alone are not a word")

    -- Bytes above 0x7F are letters: a word that is entirely non-ASCII must not
    -- be declined by the "has a letter" guard, which `%a` alone would do.
    H.eq(scope.cword_at(buf, 3, 22), "Größe", "a word with an umlaut survives the letter guard")

    local region = scope.cword_region(buf, 1, 4)
    H.ok(region, "a word yields a region")
    -- `H.ok` is a runtime assertion and tells the analyser nothing; the cast is
    -- what says "past this line it is not nil" to a reader and to LuaLS alike.
    ---@cast region -nil
    H.eq(region.sr, 0, "rows are 0-based")
    H.eq(region.sc, 4, "and start at the word's first byte")
    H.eq(region.ec, 13, "and end one past its last, the shape nvim_buf_get_text takes")
    H.eq(
      vim.api.nvim_buf_get_text(buf, region.sr, region.sc, region.er, region.ec, {})[1],
      "threshold",
      "the region really names the word"
    )
    H.eq(scope.cword_region(buf, 1, 3), nil, "no word, no region")

    -- The scope word -----------------------------------------------------------
    -- `cword` has to parse as a scope rather than fall into `rest`: in `rest` it
    -- would be read as a second language code and the command would translate
    -- the whole buffer instead.
    local s, rest = scope.parse({ "DE", "cword" }, { bufnr = buf })
    H.eq(s.kind, "cword", "cword is a scope word")
    H.eq(rest[1], "DE", "and the language is still left over for the caller")
    H.eq(#rest, 1, "only the language")

    -- The target language ------------------------------------------------------
    config.setup({})
    local hover = reload_hover()
    H.eq(hover.target(), "EN", "with no default_target the hover translates into English")

    config.setup({ translate = { default_target = "DE" } })
    H.eq(hover.target(), "DE", "a configured default_target moves the hover too")

    -- Declining vs failing -----------------------------------------------------
    -- Declining is not the same as failing, and hover.nvim treats them
    -- differently: a decline is not a page the reader has to step past.
    stub_provider(true, { "Schwelle" })
    H.eq(hover.position(buf, 1, 3), nil, "no word under the cursor: declined, not answered")

    local content = hover.position(buf, 1, 4)
    H.ok(content, "a word under the cursor is answered")
    ---@cast content -nil
    H.eq(content.lines[1], "Schwelle", "the provider's answer is the content")
    H.contains(content.title, "threshold", "the title names the word")
    H.contains(content.title, "DE", "and the language it went into")
    H.eq(content.highlight, nil, "a good answer carries no error highlight")

    -- The failure path, which is not hypothetical -------------------------------
    -- Measured 2026-09-03: the keyless Google endpoint answers over quota with
    -- an HTML page, and the provider reports that as "invalid translation
    -- response" -- true, and indistinguishable from a parse bug. A reader who
    -- gets that deserves to know it was the endpoint.
    stub_provider(false, "invalid translation response")
    local failed = hover.position(buf, 1, 4)
    H.ok(failed, "a failure after a word was found still answers")
    ---@cast failed -nil
    H.eq(failed.highlight, "HoverError", "and says so in the way hover.nvim renders errors")
    H.contains(failed.lines[1], "threshold", "the word is still named")
    H.contains(failed.lines[1], "rate limit", "and the HTML page is called what it is")

    --- The first line of whatever the hover answers for `threshold`, having
    --- asserted that it answered at all. Three near-identical assertions
    --- followed, each indexing a nilable return in place.
    ---@return string
    local function first_line()
      local c = hover.position(buf, 1, 4)
      H.ok(c, "the hover declined where it was expected to answer")
      ---@cast c -nil
      return c.lines[1]
    end

    stub_provider(false, "<html><head><title>Sorry...</title></head>")
    H.contains(
      first_line(),
      "rate limit",
      "the raw page is recognised too, not only the provider's wording for it"
    )

    stub_provider(false, "curl not found")
    H.contains(
      first_line(),
      "curl not found",
      "an unrelated failure is passed through rather than relabelled"
    )

    stub_provider(true, {})
    H.contains(
      first_line(),
      "nothing",
      "an empty success is a failure: an empty float would look like a decline"
    )

    -- A late answer ------------------------------------------------------------
    -- A hover.nvim with late answers passes `on_result`: the contribution must
    -- not wait, and calls it exactly once unless `cancel` ran first.

    --- A provider that answers only when told to, and counts its cancels.
    ---@return { answer?: fun(ok: boolean, result: any), cancels: integer }
    local function stub_slow_provider()
      local seen = { cancels = 0 }
      package.loaded["language.translate.providers.registry"] = {
        resolve = function()
          return {
            name = "slow",
            translate = function(_, _, _, _, cb)
              seen.answer = cb
              return {
                cancel = function()
                  seen.cancels = seen.cancels + 1
                end,
              }
            end,
          }
        end,
      }
      return seen
    end

    local real_notify_module = package.loaded["lib.nvim.notify"]
    local real_getmousepos = vim.fn.getmousepos
    local timeout = hover.HOVER_TIMEOUT_MS
    local home_win = vim.api.nvim_get_current_win()
    local home_buf = vim.api.nvim_win_get_buf(home_win)
    local warnings = {} ---@type string[]
    vim.api.nvim_win_set_buf(home_win, buf)
    vim.api.nvim_win_set_cursor(home_win, { 1, 4 })

    -- Under `pcall`, so that a red assertion does not leave the stand-ins.
    local late_ok, late_err = pcall(function()
      package.loaded["lib.nvim.notify"] = {
        create = function()
          return {
            warn = function(msg)
              warnings[#warnings + 1] = msg
            end,
          }
        end,
      }

      local results = {} ---@type table[]
      local function on_result(answer)
        results[#results + 1] = { content = answer }
      end

      local function ask_late()
        results, warnings = {}, {}
        return hover.position(buf, 1, 4, on_result)
      end

      --- Let scheduled callbacks and due timers run.
      local function drain(ms)
        vim.wait(ms or 20, function()
          return false
        end, 5)
      end

      hover.HOVER_TIMEOUT_MS = 10000

      local slow = stub_slow_provider()
      local pending = ask_late()
      ---@cast pending -nil
      H.eq(pending.pending, true, "no answer yet: pending")
      H.contains(pending.lines[1], "threshold", "the placeholder names the word")
      H.eq(#results, 0, "nothing delivered before the provider answers")
      slow.answer(true, { "Schwelle" })
      H.eq(#results, 1, "delivered through on_result")
      H.eq(results[1].content.lines[1], "Schwelle", "with the translation")
      H.contains(results[1].content.title, "threshold", "and the usual title")
      slow.answer(true, { "again" })
      pending.cancel()
      H.eq(#results, 1, "exactly once")
      H.eq(slow.cancels, 0, "cancel after the answer ends nothing")

      slow = stub_slow_provider()
      pending = ask_late()
      ---@cast pending -nil
      pending.cancel()
      pending.cancel()
      slow.answer(true, { "Schwelle" })
      drain()
      H.eq(slow.cancels, 1, "cancel ends the request, once")
      H.eq(#results, 0, "and nothing is delivered afterwards")
      H.eq(#warnings, 0, "nor reported: nobody waits")

      slow = stub_slow_provider()
      ask_late()
      slow.answer(false, "invalid translation response")
      drain()
      H.eq(#results, 1, "a failure ends the question")
      H.eq(results[1].content, nil, "as a decline")
      H.eq(#warnings, 1, "and the reason is notified")
      H.contains(warnings[1], "rate limit", "named as what it is")

      hover.HOVER_TIMEOUT_MS = 30
      slow = stub_slow_provider()
      ask_late()
      vim.wait(2000, function()
        return #results > 0 and #warnings > 0
      end, 5)
      H.eq(#results, 1, "a silent provider is given up on")
      H.eq(results[1].content, nil, "as a decline")
      H.eq(slow.cancels, 1, "and its request is ended")
      H.contains(warnings[1], "no answer within 30 ms", "with the reason")
      slow.answer(true, { "too late" })
      H.eq(#results, 1, "a later answer is ignored")

      -- Without on_result the same silent provider is waited for, and the float
      -- carries the reason.
      slow = stub_slow_provider()
      local blocked = hover.position(buf, 1, 4)
      ---@cast blocked -nil
      H.eq(blocked.pending, nil, "no on_result: a finished answer")
      H.eq(blocked.highlight, "HoverError", "a timeout is shown as an error")
      H.eq(slow.cancels, 1, "and the request is ended")

      hover.HOVER_TIMEOUT_MS = 10000
      stub_provider(true, { "Schwelle" })
      local direct = ask_late()
      ---@cast direct -nil
      H.eq(direct.pending, nil, "answered at once: returned, not pending")
      H.eq(direct.lines[1], "Schwelle", "with the translation")
      H.eq(#results, 0, "on_result is not used then")

      stub_provider(false, "curl not found")
      H.eq(ask_late(), nil, "an immediate failure declines")
      drain()
      H.eq(#results, 0, "without on_result")
      H.eq(#warnings, 1, "and is notified")

      H.eq(hover.position(buf, 1, 3, on_result), nil, "no word: declined with on_result too")

      -- A provider that calls back from inside its cancel: the timeout is still
      -- the reason.
      hover.HOVER_TIMEOUT_MS = 30
      local cancel_calls = 0
      package.loaded["language.translate.providers.registry"] = {
        resolve = function()
          return {
            name = "eager",
            translate = function(_, _, _, _, cb)
              return {
                cancel = function()
                  cancel_calls = cancel_calls + 1
                  cb(false, "cancelled")
                end,
              }
            end,
          }
        end,
      }
      ask_late()
      vim.wait(2000, function()
        return #results > 0 and #warnings > 0
      end, 5)
      H.eq(cancel_calls, 1, "the request is ended")
      H.eq(#results, 1, "one decline")
      H.eq(#warnings, 1, "one warning")
      H.contains(warnings[1], "no answer within 30 ms", "the timeout wins over the cancel")

      local eager = hover.position(buf, 1, 4)
      ---@cast eager -nil
      H.contains(eager.lines[1], "no answer within 30 ms", "also when the call blocks")
      hover.HOVER_TIMEOUT_MS = 10000

      -- A reader who moved on is not warned about the place left behind.
      slow = stub_slow_provider()
      ask_late()
      vim.api.nvim_win_set_cursor(home_win, { 3, 0 })
      slow.answer(false, "curl not found")
      drain()
      H.eq(#results, 1, "the question is still closed")
      H.eq(#warnings, 0, "cursor moved: no warning")
      vim.api.nvim_win_set_cursor(home_win, { 1, 4 })

      slow = stub_slow_provider()
      ask_late()
      vim.cmd("split")
      slow.answer(false, "curl not found")
      drain()
      H.eq(#warnings, 0, "another window: no warning")
      vim.cmd("close")
      vim.api.nvim_set_current_win(home_win)

      -- Asked about a place the cursor is not on: the pointer's question, which a
      -- moved pointer ends too.
      local mouse = { screenrow = 5, screencol = 5 }
      vim.fn.getmousepos = function()
        return { screenrow = mouse.screenrow, screencol = mouse.screencol }
      end
      vim.api.nvim_win_set_cursor(home_win, { 3, 0 })

      slow = stub_slow_provider()
      ask_late()
      slow.answer(false, "curl not found")
      drain()
      H.eq(#warnings, 1, "pointer still there: warned")

      slow = stub_slow_provider()
      ask_late()
      mouse.screenrow = 9
      slow.answer(false, "curl not found")
      drain()
      H.eq(#warnings, 0, "pointer moved: no warning")
    end)

    hover.HOVER_TIMEOUT_MS = timeout
    package.loaded["lib.nvim.notify"] = real_notify_module
    vim.fn.getmousepos = real_getmousepos
    vim.api.nvim_set_current_win(home_win)
    vim.api.nvim_win_set_buf(home_win, home_buf)
    if not late_ok then
      error(late_err, 0)
    end

    -- Registration -------------------------------------------------------------
    stub_hover()
    registered_as, contribution = {}, {}

    config.setup({ hover = false })
    hover = reload_hover()
    H.falsy(hover.setup(), "hover = false registers nothing")
    H.eq(#registered_as, 0, "and really does not call register")

    config.setup({ hover = true })
    hover = reload_hover()
    H.ok(hover.setup(), "the default registers")
    H.eq(registered_as[1], "language.nvim", "under the plugin's own name")
    H.eq(#contribution.positions, 1, "one position preview")
    -- Read through a `type` guard rather than indexed straight: registered as a
    -- bare function -- the shape that means "ask me on every trigger" -- this
    -- would raise instead of failing, and a spec that explodes says less than one
    -- that reports.
    local entry = contribution.positions[1]
    H.eq(
      type(entry),
      "table",
      "the position is registered in the on_request shape, not as a bare function"
    )
    H.eq(
      entry.on_request,
      true,
      "and on_request -- without it the automatic trigger would translate every word rested on"
    )
    H.ok(hover.registered(), "and the registry reports it back")

    -- Without hover.nvim at all, this is not a failure but a machine that has
    -- the optional half missing.
    package.loaded["hover.registry"] = nil
    hover = reload_hover()
    H.falsy(hover.setup(), "no hover.nvim: nothing registered, and no error")
    H.falsy(hover.registered(), "and nothing claims to be registered")

    package.loaded["hover.registry"] = nil
    package.loaded["language.translate.providers.registry"] = nil
    package.loaded["language.hover"] = nil
    config.setup({})
  end)
end
