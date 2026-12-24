-- :Translate --output=clipboard with the real clipboard tool: another program (a second xclip) reads what was copied.
-- The clipboard is that of an X server of the sheet's own (Xvfb on a free display), never the one of the person at the
-- machine: the child editor gets its DISPLAY and no WAYLAND_DISPLAY before anything asks for a clipboard.
return {
  id = "language.translate-clipboard-x11",
  title = "language.nvim: another program pastes what :Translate --output=clipboard copied",
  task = "language.nvim/abnahme-prozess-features-von-hand-echtes-netz-echte-clis-off",
  engine = "rpc",
  sizes = { { rows = 14, cols = 100 } },
  requires = {
    {
      lua = "vim.fn.has('linux') == 1 and vim.fn.executable('Xvfb') == 1 and vim.fn.executable('xclip') == 1",
      reason = "needs Xvfb and xclip (Linux)",
    },
  },
  steps = {
    {
      lua = [[vim.env.WAYLAND_DISPLAY, vim.env.DISPLAY, vim.env.TMUX = nil, nil, nil
      _G.number = ""
      _G.server = vim.fn.jobstart({ "Xvfb", "-displayfd", "1", "-nolisten", "tcp" }, {
        on_stdout = function(_, data) _G.number = _G.number .. table.concat(data, "\n") end,
      })
      vim.api.nvim_create_autocmd("VimLeavePre", {
        callback = function()
          vim.fn.jobstop(_G.server)
          vim.fn.jobwait({ _G.server }, 5000)
        end,
      })]],
      note = "an X server of the sheet's own",
    },
    { wait = [[_G.number:find("^%d+\n") ~= nil]], timeout = 20000, note = "it names its display" },
    {
      lua = [[assert(vim.g.loaded_clipboard_provider == nil, "a clipboard was already chosen")
      vim.env.DISPLAY = ":" .. vim.trim(_G.number)
      vim.g.clipboard = nil
      -- what another program gets when it pastes
      function _G.pasted()
        local r = vim.system({ "xclip", "-selection", "clipboard", "-o" }, { env = { DISPLAY = vim.env.DISPLAY } }):wait(5000)
        return r.code == 0 and r.stdout or nil
      end
      _G.L = dofile(vim.fn.getcwd() .. "/TESTS/sheets/fixtures/prepare.lua")
      _G.L.prepare({ programs = { "curl" } })
      require("language").setup({})]],
      note = "the real setup on that display; only curl is a stand-in",
    },
    { expect = "_G.pasted() == nil", note = "its clipboard is empty" },
    {
      lua = [[vim.cmd.edit("notes.txt")
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { "The fox jumps over", "the green table" })]],
      note = "a text file with two English lines",
    },
    { keys = ":Translate DE --output=clipboard buffer<CR>", note = "translate to the clipboard" },
    {
      wait = [[_G.pasted() == "Der Fuchs springt über\nder grüne Tisch"]],
      timeout = 10000,
      note = "the other program pastes the translation, both lines, umlauts intact",
    },
    {
      expect = [[_G.L.text() == "The fox jumps over\nthe green table"]],
      note = "the buffer is unchanged",
    },
  },
  judge = {},
  manual = {},
}
