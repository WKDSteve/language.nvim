-- TESTS/translate_motion_selection_spec.lua — the translate operator and the visual map take the same text with
-- every value of 'selection'; also text that ends on an umlaut.

return function(H)
  H.tracked({ options = { "selection", "operatorfunc" } }, function()
    local translate = require("language.translate")
    local motion = require("language.translate.motion")
    local run_region = translate.run_region
    local got
    ---@diagnostic disable-next-line: duplicate-set-field
    translate.run_region = function(_, o)
      got = table.concat(vim.api.nvim_buf_get_text(o.bufnr, o.sr, o.sc, o.er, o.ec, {}), "|")
    end
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_win_set_buf(0, buf)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "Größe abc Menü" })
    local ok, err = pcall(function()
      for _, selection in ipairs({ "inclusive", "exclusive", "old" }) do
        vim.o.selection = selection
        local function operator(col, keys)
          vim.api.nvim_win_set_cursor(0, { 1, col })
          motion.force_target("EN")
          motion.expr()
          vim.cmd("normal! g@" .. keys)
          return got
        end
        H.eq(operator(8, "e"), "abc", "e with selection=" .. selection)
        H.eq(operator(8, "iw"), "abc", "iw with selection=" .. selection)
        H.eq(operator(0, "iw"), "Größe", "iw over umlauts with selection=" .. selection)
        H.eq(operator(12, "$"), "Menü", "$ on an umlaut with selection=" .. selection)
        vim.api.nvim_win_set_cursor(0, { 1, 12 })
        vim.cmd("normal! viw")
        motion.force_target("EN")
        motion.visual()
        H.eq(got, "Menü", "a visual selection with selection=" .. selection)
      end
    end)
    translate.run_region = run_region
    H.ok(ok, tostring(err))
  end)
end
