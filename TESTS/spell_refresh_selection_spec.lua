-- TESTS/spell_refresh_selection_spec.lua — `:Spellcheck refresh` of a session on a selection checks the selection,
-- not the whole buffer, also after edits that moved its lines.

return function(H)
  H.tracked(function()
    local config = require("language.config")
    config.setup({ spell = { ui = { view = "quickfix" } } })
    local spell = require("language.spell")
    local actions = require("language.spell.core.actions")
    local ns = require("language.spell.ui.list").ns
    local buf = vim.api.nvim_create_buf(true, true)
    vim.api.nvim_win_set_buf(0, buf)
    local set = vim.api.nvim_buf_set_lines
    ---The marked words after a refresh, each as `line:text`.
    local function marked()
      local out = {}
      for _, d in ipairs(vim.diagnostic.get(buf, { namespace = ns })) do
        local line = vim.api.nvim_buf_get_lines(buf, d.lnum, d.lnum + 1, false)[1]
        out[#out + 1] = (d.lnum + 1) .. ":" .. line
      end
      table.sort(out)
      return table.concat(out, " ")
    end
    local function refreshed()
      spell.refresh(buf)
      return marked()
    end

    set(buf, 0, -1, false, { "zzqxa", "zzqxb", "zzqxc", "zzqxd" })
    spell.run(nil, { kind = "selection", bufnr = buf, range = { s = 2, e = 3 } })
    local seen = { run = marked(), same = refreshed() }
    set(buf, 0, 0, false, { "the" })
    seen.above = refreshed()
    set(buf, 3, 3, false, { "zzqxn" })
    seen.inside = refreshed()
    set(buf, 5, 5, false, { "the" })
    seen.below = refreshed()
    set(buf, 2, 3, false, {})
    seen.deleted = refreshed()
    actions.replace_all_in_buffer(buf, "zzqxn", "zzqxm")
    seen.replaced = refreshed()
    set(buf, 2, 4, false, { "the", "word" })
    spell.refresh(buf)
    seen.keys = #vim.tbl_filter(function(m)
      return (m.desc or ""):find("Next spell error", 1, true) ~= nil
    end, vim.api.nvim_buf_get_keymap(buf, "n"))
    config.setup({})

    H.eq(seen.run, "2:zzqxb 3:zzqxc", "the session starts with the selection")
    H.eq(seen.same, "2:zzqxb 3:zzqxc", "a refresh stays with it")
    H.eq(seen.above, "3:zzqxb 4:zzqxc", "a line above moves it")
    H.eq(seen.inside, "3:zzqxb 4:zzqxn 5:zzqxc", "a line inside belongs to it")
    H.eq(seen.below, "3:zzqxb 4:zzqxn 5:zzqxc", "a line below does not")
    H.eq(seen.deleted, "3:zzqxn 4:zzqxc", "a deleted line is gone from it")
    H.eq(seen.replaced, "3:zzqxm 4:zzqxc", "a rewritten buffer keeps it")
    H.eq(seen.keys, 0, "the session ends with the last mistake of the selection")
  end)
end
