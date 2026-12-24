-- TESTS/spell_directive_outside_range_spec.lua — a `language:disable-*` directive counts for a scan of a part of the
-- buffer (a selection, the visible lines of the live scan), also when the directive itself is outside of it.

return function(H)
  H.tracked(function()
    local native = require("language.spell.providers.native")
    local buf = vim.api.nvim_create_buf(false, true)
    local function words(lines, s, e)
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
      local out = {}
      for _, i in
        ipairs(native.scan_scope({ kind = "visible", bufnr = buf, range = { s = s, e = e } }, {}))
      do
        out[#out + 1] = i.word .. i.lnum
      end
      return table.concat(out, " ")
    end
    H.eq(
      words({ "# language:disable-next-line", "zzqxa", "zzqxb" }, 2, 3),
      "zzqxb3",
      "disable-next-line on the line above the range"
    )
    H.eq(
      words({ "# language:disable-file", "zzqxa", "zzqxb" }, 3, 3),
      "",
      "disable-file at the top"
    )
    H.eq(words({ "text", "zzqxa language:disable-line", "zzqxb" }, 2, 3), "zzqxb3", "inside")
  end)
end
