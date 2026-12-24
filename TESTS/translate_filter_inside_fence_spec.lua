-- TESTS/translate_filter_inside_fence_spec.lua — `--nocode` on a selection that starts inside a fenced block: the
-- code stays code, the prose after the fence is translated.

return function(H)
  local filter = require("language.translate.filter")
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
    "prose", -- 1
    "```lua", -- 2
    "local x = 1", -- 3
    "```", -- 4
    "more prose", -- 5
    "and more", -- 6
  })
  local function ranges(s, e)
    local out = {}
    for _, r in ipairs(filter.translatable_ranges(buf, s, e)) do
      out[#out + 1] = r.s .. "-" .. r.e
    end
    return table.concat(out, " ")
  end
  local from_code, code_only, inside, all = ranges(3, 5), ranges(3, 3), ranges(6, 6), ranges(1, 6)
  vim.api.nvim_buf_delete(buf, { force = true })
  H.eq(from_code, "5-5", "from inside the fence to the prose behind it")
  H.eq(code_only, "", "only code")
  H.eq(inside, "6-6", "a run that began above the selection is cut to it")
  H.eq(all, "1-1 5-6", "the whole buffer")
end
