-- TESTS/translate_window_late_spec.lua -- a list of the translation window (history, target language) stays open when
-- that window is closed. Its answer is not for the translation window opened after it. No engine is asked.

return function(H)
  H.tracked(function()
    local api = vim.api
    require("language.config").setup({ translate = { default_langs = { "EN", "DE" } } })
    local kit = require("ui.kit")
    local registry = require("language.translate.providers.registry")
    local history = require("language.translate.history")
    local window = require("language.translate.window")
    local real = { select = kit.select, resolve = registry.resolve, pick = history.pick }

    local answer
    local passed, err = pcall(function()
      ---@diagnostic disable: duplicate-set-field
      kit.select = function(opts)
        answer = function()
          opts.on_select("DE", 2)
        end
      end
      registry.resolve = function()
        return nil, "no engine"
      end
      history.pick = function(on_choose)
        answer = function()
          on_choose({ input = { "from the history" }, output = { "x" }, target = "DE" })
        end
      end
      ---@diagnostic enable: duplicate-set-field

      local function text()
        return table.concat(api.nvim_buf_get_lines(window._state().input_buf, 0, -1, false), "|")
      end

      window.open({ target = "EN", source_lines = { "first" } })
      window.history()
      answer()
      H.eq(text(), "from the history", "the window it was asked in takes the entry")

      window.history()
      window.close()
      window.open({ target = "EN", source_lines = { "second" } })
      answer()
      H.eq(text(), "second", "history: the window opened later keeps its text")

      vim.bo[window._state().output_buf].modifiable = true
      api.nvim_buf_set_lines(window._state().output_buf, 0, -1, false, { "translated" })
      window._state().message = nil
      window.reverse()
      window.close()
      window.open({ target = "EN", source_lines = { "third" } })
      answer()
      H.eq(window._state().target, "EN", "target: the window opened later keeps its language")
    end)
    window.close()
    vim.cmd("stopinsert")
    kit.select, registry.resolve, history.pick = real.select, real.resolve, real.pick
    if not passed then
      error(err, 0)
    end
  end)
end
