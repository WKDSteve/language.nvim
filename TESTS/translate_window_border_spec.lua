-- TESTS/translate_window_border_spec.lua — `translate.border`: the border of the two windows of `:Translate!`.

return function(H)
  H.tracked(function()
    local config = require("language.config")
    local window = require("language.translate.window")
    local notify, winborder = vim.notify, vim.fn.exists("+winborder") == 1 and vim.o.winborder
    local said = {}
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.notify = function(message)
      said[#said + 1] = tostring(message)
    end

    ---The top left corner and the title of both windows.
    local function drawn(border)
      said = {}
      config.setup({ translate = { border = border } })
      window.open({ target = "EN" })
      local out = {}
      for _, win in ipairs({ window._state().input_win, window._state().output_win }) do
        local cfg = vim.api.nvim_win_get_config(win)
        out[#out + 1] = (type(cfg.border) == "table" and cfg.border[1] or "-")
          .. (cfg.title and cfg.title[1][1] or "")
      end
      window.close()
      return table.concat(out, "|")
    end

    local ok, err = pcall(function()
      H.eq(drawn(nil), "╭ Translate → EN |╭ translation ", "rounded unless set")
      H.eq(drawn("single"), "┌ Translate → EN |┌ translation ", "another border")
      H.eq(drawn("none"), "-|-", "none, where no title is possible")
      H.eq(#said, 0, "all without a message")
      H.eq(
        drawn("roundd"),
        "╭ Translate → EN |╭ translation ",
        "an unknown name opens rounded"
      )
      H.eq(#said, 1, "and is said once for the two windows")
      H.ok(said[1]:find("translate.border", 1, true) ~= nil, "naming the option: " .. said[1])
      if winborder then
        vim.o.winborder = "double"
        H.eq(drawn(""), "╔ Translate → EN |╔ translation ", "empty follows 'winborder'")
        vim.o.winborder = ""
        H.eq(drawn(""), "-|-", "also when that is empty")
      end
    end)
    vim.notify = notify
    if winborder then
      vim.o.winborder = winborder
    end
    config.setup({})
    if not ok then
      error(err, 0)
    end
  end)
end
