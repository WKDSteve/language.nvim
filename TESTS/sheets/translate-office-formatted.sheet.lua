-- :TranslateOffice on a Word file with formatting (fixtures/formatted.docx: a heading, bold and coloured runs inside a
-- sentence, umlauts and an `&`, a link, a table, a header with a page field). Both files are unpacked again and
-- compared part by part, so nobody has to open Word: the copy differs from the original in the texts and in nothing
-- else. The ZIP tools run for real; the engine's `curl` answers from the fixture (respond.lua).
return {
  id = "language.translate-office-formatted",
  title = "language.nvim: :TranslateOffice keeps formatting and umlauts, and leaves the original as it was",
  task = "language.nvim/abnahme-prozess-features-von-hand-echtes-netz-echte-clis-off",
  engine = "rpc",
  sizes = { { rows = 14, cols = 100 } },
  steps = {
    {
      lua = [[_G.L = dofile(vim.fn.getcwd() .. "/TESTS/sheets/fixtures/prepare.lua")
      _G.L.prepare({ programs = { "curl" } })
      function _G.bytes(path)
        local f = assert(io.open(path, "rb"))
        local data = f:read("*a")
        f:close()
        return data
      end
      _G.fixture = _G.L.fixtures .. "/formatted.docx"
      assert(vim.uv.fs_copyfile(_G.fixture, "formatted.docx"))
      require("language").setup({})]],
      note = "the real setup; a formatted Word file in a fresh folder",
    },
    { keys = ":TranslateOffice formatted.docx DE<CR>", note = "translate the Word file" },
    {
      wait = [[vim.fn.filereadable("formatted.DE.docx") == 1]],
      timeout = 20000,
      note = "the translated copy is written",
    },
    {
      expect = [[_G.bytes("formatted.docx") == _G.bytes(_G.fixture)]],
      note = "the original is the same, byte for byte",
    },
    {
      lua = [[_G.unpacked = 0
      for from, to in pairs({ ["formatted.docx"] = "before", ["formatted.DE.docx"] = "after" }) do
        vim.fn.mkdir(to, "p")
        require("language.translate.office.zip").unpack(from, to, {}, function(ok, err)
          assert(ok, err)
          _G.unpacked = _G.unpacked + 1
        end)
      end
      function _G.parts(dir)
        local names = {}
        for name, kind in vim.fs.dir(dir, { depth = 9 }) do
          if kind == "file" then names[#names + 1] = name end
        end
        table.sort(names)
        return table.concat(names, " ")
      end
      -- the part of the original with the texts replaced, each exactly once
      function _G.expected(part, texts)
        local xml = _G.bytes("before/" .. part)
        for _, t in ipairs(texts) do
          local s, e = xml:find(">" .. t[1] .. "</w:t>", 1, true)
          assert(s, "not in the original: " .. t[1])
          xml = xml:sub(1, s) .. t[2] .. xml:sub(e - 5)
        end
        return xml
      end]],
      note = "unpack both files",
    },
    { wait = "_G.unpacked == 2", timeout = 20000, note = "both are unpacked" },
    {
      expect = [[_G.parts("after") == _G.parts("before") and _G.parts("after"):find("_rels/.rels", 1, true) ~= nil]],
      note = "the copy has every part of the original and no other",
    },
    {
      expect = [[_G.bytes("after/word/document.xml"):find(">Müller &amp; Söhne: der braune Tisch<", 1, true) ~= nil]],
      note = "umlauts are UTF-8 and the & is escaped",
    },
    {
      expect = [[_G.bytes("after/word/document.xml"):find('<w:b/></w:rPr><w:t>schnelle</w:t>', 1, true) ~= nil]],
      note = "the bold word is the translated one",
    },
    {
      expect = [[_G.bytes("after/word/document.xml") == _G.expected("word/document.xml", {
        { "The green table", "Der grüne Tisch" },
        { "The ", "Der " },
        { "quick", "schnelle" },
        { " brown fox jumps over the ", " braune Fuchs springt über der " },
        { "green", "grüne" },
        { " table", " Tisch" },
        { "Müller &amp; Söhne: the brown table", "Müller &amp; Söhne: der braune Tisch" },
        { "the quick fox", "der schnelle Fuchs" },
        { "brown table", "braune Tisch" },
      })]],
      note = "the document is the original with German texts: every format, the link and the table are as they were",
    },
    {
      expect = [[_G.bytes("after/word/header1.xml") == _G.expected("word/header1.xml", {
        { "the green fox", "der grüne Fuchs" },
      })]],
      note = "so is the header, with its page field",
    },
    {
      expect = [[(function()
        for _, part in ipairs({ "[Content_Types].xml", "_rels/.rels", "word/_rels/document.xml.rels", "word/styles.xml" }) do
          if _G.bytes("after/" .. part) ~= _G.bytes("before/" .. part) then return false end
        end
        return true
      end)()]],
      note = "styles, links and the list of parts are untouched",
    },
  },
  judge = {},
  manual = {},
}
