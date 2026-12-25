-- The keys of a spell session that change the word under the cursor: `<leader>z=` (the suggestion menu) and
-- `<leader>z1` (the first suggestion), with Neovim's own spell checker and dictionary. They exist in the checked
-- buffer only, go with the session, and belong to the list view (`spell.ui.view = "quickfix"`; the default, the panel, has
-- keys of its own).
return {
  id = "language.spell-fix-keys",
  feature = "language.spell-fix-keys",
  title = "language.nvim: <leader>z= and <leader>z1 correct the word under the cursor and go on to the next",
  engine = "rpc",
  prompts = "real",
  sizes = { { rows = 24, cols = 100 } },
  steps = {
    {
      lua = [[vim.g.mapleader = " "
      vim.o.swapfile = false
      require("language").setup({ spell = { providers = { buffer = { "native" } }, ui = { view = "quickfix" } } })
      _G.lines = function() return vim.api.nvim_buf_get_lines(0, 0, -1, false) end
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { "We recieve a leter.", "Then they beleive it." })
      _G.buf = vim.api.nvim_get_current_buf()
      _G.mapped = function(lhs) return vim.fn.maparg(lhs, "n", false, true).buffer == 1 end]],
      note = "two lines with three misspelled words",
    },
    { expect = [[not _G.mapped(" z1")]], note = "no key before a session" },
    { keys = ":Spellcheck en buffer<CR>" },
    { wait = [[#vim.diagnostic.get(_G.buf) == 3]], timeout = 10000, note = "three findings" },
    {
      lua = [[vim.api.nvim_set_current_win(vim.fn.bufwinid(_G.buf)); vim.api.nvim_win_set_cursor(0, { 1, 3 })]],
    },
    {
      expect = [[_G.mapped(" z1") and _G.mapped(" z=")]],
      note = "the keys are there in this buffer",
    },
    { keys = "<Space>z1" },
    {
      expect = [[_G.lines()[1] == "We receive a leter." and _G.lines()[2] == "Then they beleive it."]],
      note = "z1 takes the first suggestion for that word only",
    },
    {
      wait = [[#vim.diagnostic.get(_G.buf) == 2 and vim.fn.expand("<cword>") == "leter"]],
      timeout = 5000,
      note = "the finding is gone, the cursor is on the next one",
    },
    { input = "<Space>z=<CR>", note = "the menu, left without a choice" },
    {
      wait = [[vim.fn.expand("<cword>") == "beleive"]],
      timeout = 5000,
      note = "goes on to the next one",
    },
    { expect = [[_G.lines()[1] == "We receive a leter."]], note = "and changes nothing" },
    {
      lua = [[vim.api.nvim_win_set_cursor(0, { 1, 13 }); _G.second = vim.fn.spellsuggest("leter", 2)[2] ]],
    },
    { input = "<Space>z=2<CR>", note = "the second of the menu" },
    {
      wait = [[_G.lines()[1] == "We receive a " .. _G.second .. "."]],
      timeout = 5000,
      note = "is put in",
    },
    { keys = "u" },
    { expect = [[_G.lines()[1] == "We receive a leter."]], note = "one undo takes it back" },
    { keys = ":Spellcheck clear<CR>" },
    {
      wait = [[not _G.mapped(" z1") and not _G.mapped(" z=") and #vim.diagnostic.get(_G.buf) == 0]],
      timeout = 5000,
      note = "the session ends: keys and findings are gone",
    },
    { expect = [[vim.v.errmsg == ""]], note = "no error" },
  },
}
