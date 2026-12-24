-- TESTS/translate_output_winfixbuf_spec.lua — the answer arrives while the cursor is in a window with 'winfixbuf' (a
-- file tree, a list): the translation opens beside it.

return function(H)
  H.tracked(function()
    local fixed = vim.api.nvim_create_buf(false, true)
    vim.cmd("split")
    local win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(win, fixed)
    for _, mode in ipairs({ "buffer", "vsplit", "split", "tab" }) do
      vim.api.nvim_set_current_win(win)
      vim.wo[win][0].winfixbuf = true
      local ok, err = pcall(
        require("language.translate.output").apply,
        mode,
        { "hello" },
        { bufnr = fixed, s = 1, e = 1 }
      )
      H.ok(ok, mode .. ": " .. tostring(err))
      H.eq(vim.api.nvim_get_current_line(), "hello", mode .. ": the translation is shown")
      H.eq(vim.api.nvim_win_get_buf(win), fixed, mode .. ": the window keeps its buffer")
      H.eq(vim.wo[win].winfixbuf, true, mode .. ": and its option")
      vim.cmd("close")
    end
  end)
end
