-- The real Google endpoint (no key): :Translate DE on an English word replaces the buffer, and :Translate DE path=...
-- writes the sibling file, both in German with the umlaut intact (UTF-8 through curl's stdin and back). A live sheet:
-- it runs only with `testing sheets run --live` (never on CI), and reaches translate.googleapis.com only. The text is
-- one harmless word; the stand-in sheets (translate, translate-file) prove the flow, this one the real answer.
return {
  id = "language.translate-live",
  title = "language.nvim: :Translate DE against the real Google endpoint gives German, umlaut included (live)",
  task = "language.nvim/abnahme-prozess-features-von-hand-echtes-netz-echte-clis-off",
  engine = "rpc",
  sizes = { { rows = 14, cols = 100 } },
  live = {
    env = {},
    hosts = { "translate.googleapis.com" },
    programs = { "curl" },
    cost = "no key, no cost: two short requests with the word 'Cheese'",
  },
  requires = { { lua = "vim.fn.executable('curl') == 1", reason = "curl is not installed" } },
  steps = {
    {
      lua = [[_G.L = dofile(vim.fn.getcwd() .. "/TESTS/sheets/fixtures/prepare.lua")
      _G.L.prepare({})
      _G.L.write("cheese.md", "Cheese\n")
      require("language").setup({ translate = { markdown = { disk_cache = false } } })]],
      note = "the real setup, no stand-ins; a Markdown file with one word",
    },
    {
      lua = [[vim.cmd.edit("cheese.txt")
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { "Cheese" })]],
      note = "a text buffer with one English word",
    },
    {
      keys = ":Translate DE --output=replace buffer<CR>",
      note = "translate in place, over the real network",
    },
    {
      wait = [[_G.L.text() ~= "Cheese" and _G.L.text() ~= ""]],
      timeout = 15000,
      note = "the line was replaced",
    },
    {
      expect = [[_G.L.text() == "K\xc3\xa4se"]],
      note = "it reads Käse: German, and the umlaut survived UTF-8 on stdin and back",
    },
    { keys = ":Translate DE path=cheese.md<CR>", note = "translate the file" },
    {
      wait = [[vim.fn.filereadable("cheese.DE.md") == 1]],
      timeout = 15000,
      note = "the sibling file cheese.DE.md is written",
    },
    {
      expect = [[table.concat(vim.fn.readfile("cheese.DE.md"), "\n"):find("K\xc3\xa4se", 1, true) ~= nil]],
      note = "it holds Käse",
    },
  },
  judge = {},
  manual = {},
}
