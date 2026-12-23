-- The thesaurus against the real Datamuse API (no key): 1<leader>th takes the first synonym of the word under the
-- cursor. Which synonym Datamuse ranks first is its business, so the sheet checks that the word changed and the rest
-- of the line did not. A live sheet: only with `testing sheets run --live`, only api.datamuse.com.
return {
  id = "language.thesaurus-live",
  title = "language.nvim: 1<leader>th on a word takes a synonym from the real Datamuse (live)",
  task = "language.nvim/abnahme-prozess-features-von-hand-echtes-netz-echte-clis-off",
  engine = "rpc",
  sizes = { { rows = 14, cols = 100 } },
  live = {
    env = {},
    hosts = { "api.datamuse.com" },
    programs = { "curl" },
    cost = "no key, no cost: one request for the word 'quick'",
  },
  requires = { { lua = "vim.fn.executable('curl') == 1", reason = "curl is not installed" } },
  steps = {
    {
      lua = [[_G.L = dofile(vim.fn.getcwd() .. "/TESTS/sheets/fixtures/prepare.lua")
      _G.L.prepare({})
      vim.g.mapleader = " "
      require("language").setup({ thesaurus = { keymap = "<leader>th" } })]],
      note = "the real setup with the thesaurus key, no stand-ins",
    },
    {
      lua = [[vim.cmd.edit("notes.txt")
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { "The quick brown fox" })
      vim.api.nvim_win_set_cursor(0, { 1, 5 })]],
      note = "the cursor on 'quick'",
    },
    { keys = "1 th", note = "1<leader>th" },
    {
      wait = [[_G.L.text() ~= "The quick brown fox"]],
      timeout = 15000,
      note = "the word was replaced",
    },
    {
      expect = [[_G.L.text():match("^The (.+) brown fox$") ~= nil]],
      note = "only the word changed: 'The <synonym> brown fox'",
    },
  },
  judge = { "the synonym is a plausible one for 'quick'" },
  manual = {},
}
