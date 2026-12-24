-- TESTS/spell_two_sessions_spec.lua — spell sessions in two buffers (`spell.ui.view = "quickfix"`): ending one takes
-- its own diagnostics away and leaves the other's.

return function(H)
  H.tracked(function()
    local config = require("language.config")
    config.setup({ spell = { ui = { view = "quickfix" } } })
    local spell = require("language.spell")
    local ns = require("language.spell.ui.list").ns
    local a, b = vim.api.nvim_create_buf(true, true), vim.api.nvim_create_buf(true, true)
    local function count(buf)
      return #vim.diagnostic.get(buf, { namespace = ns })
    end
    local win = vim.api.nvim_get_current_win()
    local function in_buf(buf, fn)
      vim.api.nvim_set_current_win(win)
      vim.api.nvim_win_set_buf(win, buf)
      fn()
    end
    for _, buf in ipairs({ a, b }) do
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "zzqxa" })
      in_buf(buf, spell.run)
    end
    local before = count(a) .. count(b)
    in_buf(a, spell.clear)
    local after_a = count(a) .. count(b)
    in_buf(b, spell.clear)
    local after_b = count(a) .. count(b)
    config.setup({})
    H.eq(before, "11", "both are marked")
    H.eq(after_a, "01", "the first session ends")
    H.eq(after_b, "00", "then the second")
  end)
end
