-- TESTS/translate_window_emptied_spec.lua — the input of the translate window is emptied while a request runs: its
-- answer does not appear next to the empty input.

return function(H)
  H.tracked(function()
    local registry = require("language.translate.providers.registry")
    local window = require("language.translate.window")
    local resolve = registry.resolve
    local answer
    registry.resolve = function()
      return {
        name = "stub",
        translate = function(_, _, _, _, cb)
          local cancelled = false
          answer = function(...)
            if not cancelled then
              cb(...)
            end
          end
          return {
            cancel = function()
              cancelled = true
            end,
          }
        end,
      }
    end
    local shown
    local ok, err = pcall(function()
      window.open({ target = "EN", source_lines = { "hallo" } })
      local st = window._state()
      vim.api.nvim_buf_set_lines(st.input_buf, 0, -1, false, {})
      window.refresh()
      answer(true, { "hello" })
      shown = table.concat(vim.api.nvim_buf_get_lines(st.output_buf, 0, -1, false), "|")
    end)
    window.close()
    registry.resolve = resolve
    H.ok(ok, tostring(err))
    H.eq(shown, "", "the output stays empty")
  end)
end
