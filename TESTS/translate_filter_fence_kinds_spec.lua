-- TESTS/translate_filter_fence_kinds_spec.lua — what opens and closes a fenced block for `--nocode`.

return function(H)
  local filter = require("language.translate.filter")
  local buf = vim.api.nvim_create_buf(false, true)
  local function ranges(lines)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    local out = {}
    for _, r in ipairs(filter.translatable_ranges(buf, 1, #lines)) do
      out[#out + 1] = r.s .. "-" .. r.e
    end
    return table.concat(out, " ")
  end
  local inline = ranges({ "```x``` is inline code", "prose", "```", "code", "```", "prose" })
  local longer =
    ranges({ "````md", "```lua", "code", "```", "text in the example", "````", "prose" })
  local tildes = ranges({ "prose", "~~~lua", "code", "```", "code", "~~~", "prose" })
  local tilde_info = ranges({ "~~~ a `b`", "code", "~~~~", "prose", "~~struck~~ prose" })
  local tilde_text = ranges({ "```", "~~~", "code", "```", "prose" })
  vim.api.nvim_buf_delete(buf, { force = true })
  H.eq(inline, "2-2 6-6", "a line that starts with an inline span opens no block")
  H.eq(longer, "7-7", "a block of four backticks is not closed by three")
  H.eq(tildes, "1-1 7-7", "a block of tildes, which backticks do not close")
  H.eq(tilde_info, "4-5", "backticks may stand behind the tildes; two tildes are no fence")
  H.eq(tilde_text, "5-5", "tildes in a block of backticks are its text")
end
