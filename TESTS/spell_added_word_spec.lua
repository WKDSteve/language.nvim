-- TESTS/spell_added_word_spec.lua — a word added to the dictionary is gone from the next scan of the buffer, although
-- the text (and with it `changedtick`, the key of the scan cache) is the same.

return function(H)
  H.tracked({ options = { "spellfile" } }, function()
    local config = require("language.config")
    local collect = require("language.spell.core.collect")
    local dir, cleanup = H.fixture("spell-added-word")
    config.setup({ spell = { dictionary = { use_spellfile = false } } })
    local cfg = config.get().spell
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_win_set_buf(0, buf)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "zzqxa zzqxb zzqxc" })
    local function words()
      return table.concat(
        vim.tbl_map(function(i)
          return i.word
        end, collect.scan({ kind = "buffer", bufnr = buf }, cfg)),
        " "
      )
    end
    local ok, err = pcall(function()
      H.eq(words(), "zzqxa zzqxb zzqxc", "three unknown words")
      H.ok(require("language.spell.core.actions").add_to_dict("zzqxa"), "added for the session")
      H.eq(words(), "zzqxb zzqxc", "the panel that opens again does not list it")

      vim.bo[buf].spellfile = dir .. "/own.utf-8.add"
      H.eq(words(), "zzqxb zzqxc", "scanned with a word file")
      vim.cmd("silent spellgood zzqxb")
      H.eq(words(), "zzqxc", "a word added with zg is gone, too")
    end)
    vim.bo[buf].spellfile = ""
    cleanup()
    config.setup({})
    H.ok(ok, tostring(err))
  end)
end
