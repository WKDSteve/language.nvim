-- The shell engine with a real `trans` (translate-shell): a block of several lines goes to it on stdin, `trans`
-- answers line by line. The count of lines, the empty line in its place, `&` and the umlaut have to come back. Needs
-- `trans` on the PATH (a reported skip without it: nothing is installed for the sheet) and runs only with `--live`.
-- On Windows `trans` is often a `.cmd` shim: run it there once as well, that is the case this sheet exists for.
return {
  id = "language.translate-shell-live",
  title = "language.nvim: engine = 'shell' with a real trans keeps lines, the empty line, & and umlauts (live)",
  task = "language.nvim/abnahme-prozess-features-von-hand-echtes-netz-echte-clis-off",
  engine = "rpc",
  sizes = { { rows = 14, cols = 100 } },
  live = {
    env = {},
    hosts = { "translate.google.com", "translate.googleapis.com" },
    programs = { "trans" },
    cost = "no key, no cost: four short lines through translate-shell",
  },
  requires = {
    {
      lua = "vim.fn.executable('trans') == 1",
      reason = "trans (translate-shell) is not installed",
    },
  },
  steps = {
    {
      lua = [[_G.L = dofile(vim.fn.getcwd() .. "/TESTS/sheets/fixtures/prepare.lua")
      _G.L.prepare({})
      require("language").setup({ translate = { engine = "shell", fallback = {} } })]],
      note = "the real setup with the shell engine and no fallback, so a failing trans cannot hide behind Google",
    },
    {
      lua = [[vim.cmd.edit("block.txt")
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { "Hello", "", 'Say "hi" & goodbye', "Cheese" })]],
      note = "four lines: an empty one, a quote and an ampersand, and a word with an umlaut in German",
    },
    { keys = ":Translate DE --output=replace buffer<CR>", note = "translate the block" },
    {
      wait = [[_G.L.text() ~= "Hello\n\nSay \"hi\" & goodbye\nCheese"]],
      timeout = 30000,
      note = "the block was replaced",
    },
    { expect = [[vim.api.nvim_buf_line_count(0) == 4]], note = "the same number of lines" },
    {
      expect = [[vim.api.nvim_buf_get_lines(0, 1, 2, false)[1] == ""]],
      note = "the empty line is still line 2",
    },
    {
      expect = [[vim.api.nvim_buf_get_lines(0, 2, 3, false)[1]:find("&", 1, true) ~= nil]],
      note = "the & came back",
    },
    {
      expect = [[vim.api.nvim_buf_get_lines(0, 3, 4, false)[1]:find("K\xc3\xa4se", 1, true) ~= nil]],
      note = "Käse: the umlaut survived stdin and back",
    },
  },
  judge = {
    "line 3 still has its quotation marks around the greeting (a translation may set other ones)",
  },
  manual = {},
}
