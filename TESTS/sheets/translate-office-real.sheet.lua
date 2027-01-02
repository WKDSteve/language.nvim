-- :TranslateOffice against the REAL Google endpoint (no key), and the copy opened in the program the machine opens a
-- .docx in: Word or LibreOffice shows a window with its name and closes it again (a broken archive brings a repair
-- question or no window), and the document part holds a German word. translate-office-formatted.sheet.lua compares the
-- parts with a stand-in engine, without Word. It runs only with `testing sheets run --live --real-desktop` (never on CI), opens a
-- window on the screen of the person at the machine, and reaches translate.googleapis.com only. Windows only: the
-- `window` step of testing.nvim is. The program is started itself, by its install path: the default opener of
-- Windows is `cmd /c start`, which the network guard of a live sheet does not let through.
return {
  id = "language.translate-office-real",
  title = "language.nvim: a :TranslateOffice copy from the real endpoint opens in the office program (live)",
  task = "language.nvim/abnahme-prozess-features-von-hand-echtes-netz-echte-clis-off",
  engine = "rpc",
  sizes = { { rows = 14, cols = 100 } },
  live = {
    env = {},
    hosts = { "translate.googleapis.com" },
    programs = { "curl", "tar", "unzip", "zip", "7z", "WINWORD", "soffice" },
    cost = "no key, no cost: one short request; an office window opens and closes. Close Word and LibreOffice first: a failed run ends the one it started",
  },
  requires = {
    {
      lua = [[vim.fn.has("win32") == 1]],
      reason = "the window of another program is checked on Windows only",
    },
    { lua = [[vim.fn.executable("curl") == 1]], reason = "curl is not installed" },
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/fixtures/office_program.lua") ~= nil]],
      reason = "neither Word nor LibreOffice is installed in its usual folder",
    },
    {
      lua = [[(function()
        local tools = require("language.translate.office.zip").tools()
        return tools.unpack ~= nil and tools.pack ~= nil
      end)()]],
      reason = "no ZIP tool (bsdtar, zip and unzip, or 7z): start from PowerShell or cmd, not from Git Bash",
    },
  },
  steps = {
    {
      lua = [[_G.office = dofile(vim.fn.getcwd() .. "/TESTS/sheets/fixtures/office_program.lua")
      _G.L = dofile(vim.fn.getcwd() .. "/TESTS/sheets/fixtures/prepare.lua")
      local dir = _G.L.prepare({})
      assert(vim.uv.fs_copyfile(_G.L.fixtures .. "/report.docx", "report.docx"))
      _G.copy = dir .. "/report.DE.docx"
      require("language").setup({})]],
      note = "the real setup, no stand-ins; a Word file with one English sentence in a fresh folder",
    },
    { keys = ":TranslateOffice report.docx DE<CR>", note = "translate the Word file" },
    {
      wait = [[vim.fn.filereadable(_G.copy) == 1]],
      timeout = 30000,
      note = "the translated copy is written",
    },
    {
      lua = [[_G.unpacked = false
      vim.fn.mkdir("after", "p")
      require("language.translate.office.zip").unpack(_G.copy, "after", {}, function(ok, err)
        _G.unpack_err = not ok and tostring(err) or nil
        _G.unpacked = true
      end)]],
    },
    { wait = "_G.unpacked", timeout = 20000 },
    { expect = "_G.unpack_err == nil", note = "the copy unpacks" },
    {
      expect = [[(function()
        local xml = table.concat(vim.fn.readfile("after/word/document.xml"), "\n")
        return xml:find("Fuchs", 1, true) ~= nil and xml:find("fox", 1, true) == nil
      end)()]],
      note = "its document part is German: the fox is a Fuchs",
    },
    {
      lua = [[_G.office_done = false
      vim.system({ _G.office, (_G.copy:gsub("/", "\\")) }, { detach = true }, function()
        _G.office_done = true
      end)]],
      note = "opened in the office program",
    },
    {
      window = "report.DE",
      process = { "WINWORD", "soffice", "soffice.bin" },
      timeout = 60000,
      note = "Word or LibreOffice shows it",
    },
    { close = "report.DE", timeout = 20000, note = "and closes it again, asking nothing" },
    -- the program is a child of the test editor, which ends its whole process tree: let it finish first
    { wait = "_G.office_done", timeout = 30000, note = "the program has ended" },
  },
  judge = {},
  manual = {},
}
