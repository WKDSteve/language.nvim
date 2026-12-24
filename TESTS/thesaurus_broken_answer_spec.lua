-- TESTS/thesaurus_broken_answer_spec.lua — a Datamuse answer with something else than objects in its list.

return function(H)
  local thesaurus = require("language.thesaurus")
  local ok, words =
    pcall(thesaurus.parse_datamuse, '[null, 3, "x", {"word": "quick"}, {"word": null}]', 20)
  H.ok(ok, "does not raise: " .. tostring(words))
  H.eq(table.concat(words, " "), "quick", "and gives the words that are there")
end
