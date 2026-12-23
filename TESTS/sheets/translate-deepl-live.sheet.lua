-- DeepL with a real key, measured: how many units of a Markdown document lose a {n} placeholder, how fast a batch is,
-- and that the answer keeps the line count. The key comes from $DEEPL_API_KEY and reaches the child only through
-- `live.env`; the sheet never reads or prints it (the run masks it). Without the variable the sheet is a reported skip
-- with the reason: the real run is a run by hand (docs/FEATURES/TRANSLATE.md gets the numbers).
-- Run: `$env:DEEPL_API_KEY = '...'` then `testing sheets run --sheet language.translate-deepl-live --live`.
return {
  id = "language.translate-deepl-live",
  title = "language.nvim: translate_markdown with DeepL keeps the placeholders; measure failures and batch time (live)",
  task = "language.nvim/abnahme-prozess-features-von-hand-echtes-netz-echte-clis-off",
  engine = "rpc",
  sizes = { { rows = 14, cols = 100 } },
  live = {
    env = { "DEEPL_API_KEY" },
    hosts = { "api-free.deepl.com", "api.deepl.com" },
    programs = { "curl" },
    cost = "DeepL Free: about 3 000 characters of the fixture readme_de.md (73 lines), one request per 40 units",
  },
  steps = {
    {
      lua = [[_G.ROOT = vim.fn.getcwd()
      _G.L = dofile(_G.ROOT .. "/TESTS/sheets/fixtures/prepare.lua")
      _G.L.prepare({})
      require("language").setup({ translate = { engine = "deepl", fallback = {}, markdown = { disk_cache = false } } })]],
      note = "the real setup with DeepL and no fallback",
    },
    {
      lua = [[_G.LINES = vim.fn.readfile(_G.ROOT .. "/TESTS/fixtures/markdown/readme_de.md")
      _G.R = nil
      require("language").translate_markdown(_G.LINES, { target = "EN", source = "DE", cache = false, concurrency = 1 }, function(ok, lines, info)
        _G.R = { ok = ok, lines = lines, info = info }
      end)]],
      note = "translate the German README fixture to English, one request at a time",
    },
    { wait = [[_G.R ~= nil]], timeout = 60000, note = "the answer arrived" },
    { expect = [[_G.R.ok == true]], note = "the call succeeded" },
    { expect = [[#_G.R.lines == #_G.LINES]], note = "as many lines as went in" },
    {
      measure = [[_G.R.info.failed]],
      name = "units that stayed German (a lost placeholder)",
      unit = "units",
    },
    { measure = [[_G.R.info.retries]], name = "retries", unit = "retries" },
    { measure = [[_G.R.info.requests]], name = "requests", unit = "requests" },
    { measure = [[_G.R.info.ms]], name = "cold run of the whole document", unit = "ms" },
  },
  judge = {
    "the numbers decide whether {n} is enough or DeepL's tag_handling would bring fewer failures",
  },
  manual = {},
}
