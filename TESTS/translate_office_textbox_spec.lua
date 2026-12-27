-- TESTS/translate_office_textbox_spec.lua — a Word paragraph that anchors a text box holds further paragraphs inside
-- it. Its own text, before and behind the box, is translated like any other.

return function(H)
  local xml = require("language.translate.office.xml")

  local function box(text)
    return "<w:txbxContent><w:p><w:r><w:t>" .. text .. "</w:t></w:r></w:p></w:txbxContent>"
  end
  local part = table.concat({
    "<w:body>",
    "<w:p><w:r><w:t>before</w:t></w:r>",
    "<w:r><mc:AlternateContent><mc:Choice>" .. box("inside") .. "</mc:Choice>",
    "<mc:Fallback>" .. box("fallback") .. "</mc:Fallback></mc:AlternateContent></w:r>",
    "<w:r><w:t>behind</w:t></w:r></w:p>",
    '<w:p w:rsidR="00AA"/>',
    "<w:p><w:r><w:t>next</w:t></w:r></w:p>",
    "</w:body>",
  })

  local lines = {}
  for _, para in ipairs(xml.collect(part)) do
    lines[#lines + 1] = para.line
  end
  H.eq(
    table.concat(lines, "|"),
    "before{1}behind|inside|fallback|next",
    "the paragraphs, in document order"
  )

  local out, changed = xml.apply(part, function(line)
    return (line:upper())
  end)
  H.eq(changed, 4, "every paragraph changed")
  local expected = part
  for _, word in ipairs({ "before", "behind", "inside", "fallback", "next" }) do
    expected = expected:gsub(">" .. word .. "<", ">" .. word:upper() .. "<")
  end
  H.eq(out, expected, "only the texts differ")
end
