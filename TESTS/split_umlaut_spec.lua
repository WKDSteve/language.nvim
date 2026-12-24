-- TESTS/split_umlaut_spec.lua — core.split and letters outside ASCII: an umlaut is a letter of its subword.

return function(H)
  local split = require("language.spell.core.split")
  local function parts(word)
    local out = {}
    for _, p in ipairs(split.split(word)) do
      H.eq(word:sub(p.offset + 1, p.offset + #p.sub), p.sub, "the offset is a byte offset")
      out[#out + 1] = p.sub
    end
    return table.concat(out, "|")
  end
  H.eq(parts("ÄnderungsDatum"), "Änderungs|Datum", "at the start of a subword")
  H.eq(parts("maxGröße_2"), "max|Größe", "in the middle")
  H.eq(parts("neueÜbung"), "neue|Übung", "an upper case umlaut starts one")
  H.eq(parts("ÖBBTicket"), "ÖBB|Ticket", "an acronym before a word")
end
