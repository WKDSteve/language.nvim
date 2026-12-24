-- TESTS/spell_refresh_other_session_spec.lua — the last mistake of a buffer is fixed, and the refresh (it comes a
-- moment later) finds another buffer with a session of its own in the window: only the finished session ends.

return function(H)
  H.tracked(function()
    local config = require("language.config")
    config.setup({ spell = { ui = { view = "quickfix" } } })
    local spell = require("language.spell")
    local ns = require("language.spell.ui.list").ns
    local win = vim.api.nvim_get_current_win()
    local a, b = vim.api.nvim_create_buf(true, true), vim.api.nvim_create_buf(true, true)
    local function mapped(buf)
      return #vim.tbl_filter(function(m)
        return (m.desc or ""):find("Next spell error", 1, true) ~= nil
      end, vim.api.nvim_buf_get_keymap(buf, "n"))
    end
    for _, buf in ipairs({ a, b }) do
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "zzqxa" })
      vim.api.nvim_set_current_win(win)
      vim.api.nvim_win_set_buf(win, buf)
      spell.run()
    end
    vim.api.nvim_set_current_win(win)
    local before = mapped(a) .. mapped(b)
    vim.api.nvim_buf_set_lines(a, 0, -1, false, { "the word" })
    spell.refresh(a)
    local after = mapped(a) .. mapped(b)
    local marks = #vim.diagnostic.get(b, { namespace = ns })
    spell.clear()
    config.setup({})
    H.eq(before, "11", "two sessions with their keys")
    H.eq(after, "01", "the session of the corrected buffer ends")
    H.eq(marks, 1, "the other one keeps its mark")
  end)
end
