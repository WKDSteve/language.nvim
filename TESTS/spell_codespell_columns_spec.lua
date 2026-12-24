-- TESTS/spell_codespell_columns_spec.lua — codespell reports no column; the issue still has the place of its word,
-- so that a jump lands on it and a correction is not refused.

return function(H)
  H.tracked(function()
    local dir, cleanup = H.fixture("codespell-columns")
    local line = "Größe: teh cat and teh dog"
    vim.fn.writefile({ line }, dir .. "/a.md")
    local issues = require("language.spell.providers.codespell").parse(
      "./a.md:1: teh ==> the\n./a.md:1: teh ==> the\n./a.md:7: teh ==> the\n",
      dir
    )
    cleanup()
    local first = line:find("teh", 1, true)
    H.eq(issues[1].col, first, "the first occurrence")
    H.eq(issues[1].end_col, first + 3, "with its end")
    H.eq(issues[2].col, line:find("teh", first + 3, true), "the second finding is the second one")
    H.eq(issues[3].col, 1, "a line that is not there: the start")
  end)
end
