-- <leader>ss with cspell's sidecar and the real global cspell (`npm i -g cspell`): the panel shows cspell's findings.
-- A reported skip without node, npm or cspell (nothing is installed for the sheet). No network.
return {
  id = "language.spell-cspell-real",
  title = "language.nvim: <leader>ss with the cspell sidecar and a real global cspell shows its findings",
  task = "language.nvim/abnahme-prozess-features-von-hand-echtes-netz-echte-clis-off",
  engine = "rpc",
  sizes = { { rows = 16, cols = 100 } },
  requires = {
    {
      lua = "vim.fn.executable('node') == 1 and vim.fn.executable('npm') == 1",
      reason = "node or npm is not installed",
    },
    {
      lua = "vim.fn.executable('cspell') == 1",
      reason = "cspell is not installed globally (npm i -g cspell)",
    },
  },
  steps = {
    {
      lua = [[_G.L = dofile(vim.fn.getcwd() .. "/TESTS/sheets/fixtures/prepare.lua")
      _G.L.prepare({})
      vim.g.mapleader = " "
      require("language").setup({ spell = { providers = { buffer = { "cspell_server" } } } })]],
      note = "the real setup with the sidecar provider",
    },
    {
      lua = [[vim.cmd.edit("notes.txt")
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { "You will recieve a reply soon." })]],
      note = "a text file with one misspelling",
    },
    { keys = " ss", note = "<leader>ss: the review panel of the buffer" },
    {
      wait = [[_G.L.panel_shows("recieve")]],
      timeout = 30000,
      note = "the panel lists the misspelled word",
    },
  },
  judge = { "a second <leader>ss comes without a noticeable delay (the sidecar is kept)" },
  manual = {},
}
