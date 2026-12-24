-- TESTS/translate_window_message_spec.lua — the translate window while it shows a message ("…", an error) instead of
-- a translation: it is not copied, not recorded and not promoted to the input.

return function(H)
  H.tracked(function()
    local registry = require("language.translate.providers.registry")
    local window = require("language.translate.window")
    local history = require("language.translate.history")
    local kit = require("ui.kit")
    local resolve, record, select, setreg =
      registry.resolve, history.record, kit.select, vim.fn.setreg
    local answer, recorded, copied = nil, 0, {}
    registry.resolve = function()
      return {
        name = "stub",
        translate = function(_, _, _, _, cb)
          answer = cb
          return { cancel = function() end }
        end,
      }
    end
    history.record = function()
      recorded = recorded + 1
    end
    ---@diagnostic disable-next-line: duplicate-set-field
    kit.select = function() end
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.fn.setreg = function(name, text)
      copied[name] = text
    end
    local ok, err = pcall(function()
      window.open({ target = "EN", source_lines = { "hallo" } })
      local st = window._state()
      local function press(lhs)
        vim.api.nvim_buf_call(st.input_buf, function()
          vim.fn.maparg(lhs, "n", false, true).callback()
        end)
      end
      local function check(what)
        press("<C-y>")
        press("<C-r>")
        H.eq(copied['"'], nil, "<C-y> copies nothing " .. what)
        H.eq(recorded, 0, "and records nothing " .. what)
        H.eq(
          vim.api.nvim_buf_get_lines(st.input_buf, 0, -1, false)[1],
          "hallo",
          "<C-r> leaves the input " .. what
        )
      end
      check("while the request runs")
      answer(false, "timeout\nsecond line")
      H.eq(
        vim.api.nvim_buf_get_lines(st.output_buf, 0, -1, false)[1],
        "(error: timeout",
        "the error is shown"
      )
      check("after an error")
      window.refresh()
      answer(true, { "hello" })
      press("<C-y>")
      H.eq(copied['"'], "hello", "a translation is copied")
      H.eq(recorded, 1, "and recorded")
    end)
    window.close()
    registry.resolve, history.record, kit.select, vim.fn.setreg = resolve, record, select, setreg
    H.ok(ok, tostring(err))
  end)
end
