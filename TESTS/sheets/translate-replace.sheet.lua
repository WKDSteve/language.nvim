-- :TranslateReplace changes the text it translates: a range of the buffer, the visual selection, a file. What must not
-- happen beside that is looked at as well: lines outside the range, a file whose question was answered with No, and a
-- file with unsaved text. The engine's `curl` answers from the fixture (TESTS/sheets/fixtures/respond.lua).
return {
  id = "language.translate-replace",
  feature = "language.translate",
  title = "language.nvim: :TranslateReplace replaces a range, a selection and a file, and asks before the file",
  engine = "rpc",
  -- the question before a file is overwritten (`confirm()`) is answered by typing
  prompts = "real",
  sizes = { { rows = 14, cols = 100 } },
  steps = {
    {
      lua = [[_G.L = dofile(vim.fn.getcwd() .. "/TESTS/sheets/fixtures/prepare.lua")
      _G.L.prepare({ programs = { "curl" } })
      vim.o.swapfile = false
      _G.said = {}
      vim.notify = function(msg) table.insert(_G.said, tostring(msg)) end
      _G.heard = function(text) return table.concat(_G.said, "\n"):find(text, 1, true) ~= nil end
      _G.L.write("notes.md", "The quick brown fox\n")
      _G.L.write("other.md", "the green table\n")
      _G.file = function(name) return table.concat(vim.fn.readfile(name), "\n") end
      _G.text = function() return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "|") end
      require("language").setup({ translate = { markdown = { disk_cache = false } } })
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { "the first", "The quick fox", "the green table", "the last" })]],
      note = "the real setup; two files and a buffer of four lines",
    },
    { keys = ":2TranslateReplace DE<CR>" },
    {
      wait = [[_G.text() == "the first|Der schnelle Fuchs|the green table|the last"]],
      timeout = 10000,
      note = "a line range: that line only",
    },
    { keys = "u" },
    {
      expect = [[_G.text() == "the first|The quick fox|the green table|the last"]],
      note = "one undo takes it back",
    },
    { keys = "3GV:TranslateReplace DE selection<CR>" },
    {
      wait = [[_G.text() == "the first|The quick fox|der grüne Tisch|the last"]],
      timeout = 10000,
      note = "the selected line only",
    },

    {
      input = ":TranslateReplace DE path=notes.md<CR><CR>",
      note = "a file: it asks, <CR> takes the default",
    },
    { wait = [[_G.heard("cancelled")]], timeout = 5000, note = "which is No" },
    { expect = [[_G.file("notes.md") == "The quick brown fox"]], note = "the file is as it was" },
    { input = ":TranslateReplace DE path=notes.md<CR>y", note = "asked again: yes" },
    {
      wait = [[_G.file("notes.md") == "Der schnelle braune Fuchs"]],
      timeout = 10000,
      note = "the file is replaced",
    },

    { keys = ":edit! other.md<CR>" },
    { keys = "Gomy unsaved line<Esc>" },
    { keys = ":TranslateReplace! DE path=other.md<CR>", note = "! asks nothing" },
    {
      wait = [[_G.heard("unsaved")]],
      timeout = 10000,
      note = "but a file with unsaved text is left out, and named",
    },
    {
      expect = [[_G.file("other.md") == "the green table" and _G.text() == "the green table|my unsaved line" and vim.bo.modified]],
      note = "on disk and in the buffer",
    },
    { keys = ":silent write<CR>" },
    { keys = ":TranslateReplace! DE path=other.md<CR>" },
    {
      wait = [[_G.file("other.md"):find("der grüne Tisch", 1, true) ~= nil]],
      timeout = 10000,
      note = "saved: replaced without a question",
    },
    { expect = [[vim.v.errmsg == ""]], note = "no error" },
  },
  judge = {},
  manual = {}, -- the real network: translate-live.sheet.lua
}
