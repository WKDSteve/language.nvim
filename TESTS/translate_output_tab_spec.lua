-- TESTS/translate_output_tab_spec.lua — `--output=tab` adds one buffer, the translation.

return function(H)
  H.tracked(function()
    local source = vim.api.nvim_create_buf(true, false)
    local before = #vim.fn.getbufinfo({ buflisted = 1 })
    local tabs = #vim.api.nvim_list_tabpages()
    require("language.translate.output").apply("tab", { "hello" }, { bufnr = source, s = 1, e = 1 })
    H.eq(#vim.api.nvim_list_tabpages(), tabs + 1, "a new tab")
    H.eq(vim.api.nvim_get_current_line(), "hello", "with the translation")
    H.eq(#vim.fn.getbufinfo({ buflisted = 1 }), before + 1, "and no empty buffer beside it")
  end)
end
