-- TESTS/thesaurus_umlaut_spec.lua — the word under the cursor with letters outside ASCII is looked up and replaced as
-- a whole.

return function(H)
  H.tracked(function()
    local config = require("language.config")
    local thesaurus = require("language.thesaurus")
    local asked = {}
    config.setup({
      thesaurus = {
        source = "custom",
        custom = function(word, cb)
          asked[#asked + 1] = word
          cb({ "hübsche" })
        end,
      },
    })
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_win_set_buf(0, buf)
    local line = "die „schöne“ Übung – café"
    local ok, err = pcall(function()
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { line })
      for _, case in ipairs({
        { "chöne", "schöne" },
        { "öne", "schöne" },
        { "Übung", "Übung" },
        { "afé", "café" },
      }) do
        vim.api.nvim_win_set_cursor(0, { 1, assert(line:find(case[1], 1, true)) - 1 })
        H.eq((thesaurus.word_under_cursor()), case[2], "the cursor on " .. case[1])
      end
      vim.api.nvim_win_set_cursor(0, { 1, assert(line:find("öne", 1, true)) - 1 })
      thesaurus.replace_under_cursor(1)
      H.eq(asked[1], "schöne", "the whole word is looked up")
      H.eq(
        vim.api.nvim_buf_get_lines(buf, 0, -1, false)[1],
        "die „hübsche“ Übung – café",
        "and replaced, without the quotes around it"
      )
    end)
    config.setup({})
    H.ok(ok, tostring(err))
  end)
end
