-- TESTS/spell_cspell_columns_spec.lua — the cspell CLI reports columns in UTF-16 units; an issue has byte columns.

return function(H)
  H.tracked(function()
    local dir, cleanup = H.fixture("cspell-columns")
    local line = "Größe 😀 recieve"
    vim.fn.writefile({ "plain recieve", line }, dir .. "/a.md")
    local issues = require("language.spell.providers.cspell").parse(
      "./a.md:1:7 - Unknown word (recieve)\n./a.md:2:10 - Unknown word (recieve)\n",
      dir
    )
    cleanup()
    H.eq(#issues, 2, "two findings")
    H.eq(issues[1].col, 7, "ASCII in front: as reported")
    H.eq(line:sub(issues[2].col, issues[2].end_col - 1), "recieve", "the span covers the word")
  end)
end
