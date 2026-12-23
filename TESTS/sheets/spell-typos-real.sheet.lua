-- :Spellcheck cwd with the real `typos` CLI (no stand-in, no network): the project below has one misspelling, and the
-- panel has to list it. A reported skip where typos is not installed (nothing is installed for the sheet).
return {
  id = "language.spell-typos-real",
  title = "language.nvim: :Spellcheck cwd with the real typos lists the misspelling of a project",
  task = "language.nvim/abnahme-prozess-features-von-hand-echtes-netz-echte-clis-off",
  engine = "rpc",
  sizes = { { rows = 16, cols = 100 } },
  requires = { { lua = "vim.fn.executable('typos') == 1", reason = "typos is not installed" } },
  steps = {
    {
      lua = [[_G.L = dofile(vim.fn.getcwd() .. "/TESTS/sheets/fixtures/prepare.lua")
      _G.L.prepare({})
      vim.fn.mkdir("docs", "p")
      _G.L.write("docs/guide.md", "# Guide\n\nYou will recieve a reply.\n")
      _G.L.write("README.md", "# Project\n\nNothing wrong here.\n")
      require("language").setup({})]],
      note = "the real setup; a project with one misspelling in docs/guide.md",
    },
    { keys = ":Spellcheck cwd<CR>", note = "scan the project with the real typos" },
    {
      wait = [[_G.L.panel_shows("recieve")]],
      timeout = 20000,
      note = "the panel lists the misspelled word",
    },
    { expect = [[not _G.L.panel_shows("Nothing wrong")]], note = "the clean file is not listed" },
  },
  judge = {},
  manual = {},
}
