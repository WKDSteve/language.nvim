-- :Translate --output=clipboard against the REAL Google endpoint (no key) and the REAL clipboard of the machine: what
-- another program would paste afterwards is the German text, umlaut included (translate-clipboard.sheet.lua proves the
-- flow with stand-ins, translate-clipboard-x11.sheet.lua another program on a display of its own). It runs only with
-- `testing sheets run --live --real-desktop` (never on CI) and reaches translate.googleapis.com only, with one harmless word.
-- `clipboard = "real"`: testing.nvim keeps what the clipboard held and puts it back when the run ends, after a failed
-- step too. The clipboard holds something else first, so an old content cannot pass. No `feature`
-- (`language.translate-clipboard` has its sheet): without a clipboard tool it is a reported skip. Where another program holds the clipboard just then, lib.nvim
-- falls back to PowerShell, which the network guard of a live sheet blocks: run the sheet again.
return {
  id = "language.translate-clipboard-real",
  title = "language.nvim: :Translate DE --output=clipboard puts German on the real clipboard (live)",
  task = "language.nvim/abnahme-prozess-features-von-hand-echtes-netz-echte-clis-off",
  engine = "rpc",
  clipboard = "real",
  sizes = { { rows = 14, cols = 100 } },
  live = {
    env = {},
    hosts = { "translate.googleapis.com" },
    programs = { "curl", "win32yank", "wl-copy", "wl-paste", "xclip", "xsel", "pbcopy", "pbpaste" },
    cost = "no key, no cost: one short request with the word 'Cheese'; the clipboard is written and put back",
  },
  requires = {
    { lua = [[vim.fn.executable("curl") == 1]], reason = "curl is not installed" },
    { lua = [[vim.fn.has("clipboard") == 1]], reason = "Neovim finds no clipboard tool here" },
  },
  steps = {
    {
      lua = [[_G.L = dofile(vim.fn.getcwd() .. "/TESTS/sheets/fixtures/prepare.lua")
      _G.L.prepare({})
      require("language").setup({})
      vim.cmd.edit("cheese.txt")
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { "Cheese" })]],
      note = "the real setup, no stand-ins; a text buffer with one English word",
    },
    { copy = "before the translation", note = "something else in the clipboard" },
    { keys = ":Translate DE --output=clipboard buffer<CR>", note = "translate to the clipboard" },
    {
      clipboard = "text",
      match = "^Käse%s*$",
      timeout = 20000,
      note = "another program pastes Käse: German, the umlaut intact",
    },
    { expect = [[_G.L.text() == "Cheese"]], note = "the buffer is unchanged" },
  },
  judge = {},
  manual = {},
}
