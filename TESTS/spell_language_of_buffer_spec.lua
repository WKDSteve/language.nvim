-- TESTS/spell_language_of_buffer_spec.lua — a buffer is checked in its own 'spelllang', also when another one is the
-- current buffer by then (a scan after a delay, a scan of a folder with open files).

return function(H)
  H.tracked(function()
    local native = require("language.spell.providers.native")
    local british = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(british, 0, -1, false, { "The colour and the color." })
    vim.bo[british].spelllang = "en_gb"
    local american = vim.api.nvim_create_buf(false, true)
    vim.bo[american].spelllang = "en_us"
    vim.api.nvim_win_set_buf(0, american)
    local issues = native.scan_scope({ kind = "buffer", bufnr = british }, {})
    H.eq(#issues, 1, "one word")
    H.eq(issues[1].word, "color", "the one that is wrong in British English")
    H.eq(vim.api.nvim_get_current_buf(), american, "the current buffer stays")
  end)
end
