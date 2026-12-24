-- TESTS/translate_files_format_spec.lua — a translated file has the byte order mark, the line ends and the (missing)
-- last line end of its source.

return function(H)
  H.tracked(function()
    local config = require("language.config")
    config.setup({ translate = { history = { enable = false } } })
    local dir, cleanup = H.fixture("translate-files-format")
    local provider = {
      translate = function(lines, _, _, _, cb)
        cb(true, vim.tbl_map(string.upper, lines))
      end,
    }
    local function bytes(path)
      local fd = assert(io.open(path, "rb"))
      local data = fd:read("*a")
      fd:close()
      return data
    end
    local ok, err = pcall(function()
      for name, case in pairs({
        crlf = { "one\r\n\r\ntwo\r\n", "ONE\r\n\r\nTWO\r\n" },
        bom = { "\239\187\191one\r\ntwo", "\239\187\191ONE\r\nTWO" },
        plain = { "one\ntwo\n", "ONE\nTWO\n" },
        open_end = { "one\ntwo", "ONE\nTWO" },
      }) do
        for _, mode in ipairs({ "suffix", "replace" }) do
          local path = ("%s/%s.md"):format(dir, name)
          local fd = assert(io.open(path, "wb"))
          fd:write(case[1])
          fd:close()
          local done = false
          require("language.translate.files").process(
            provider,
            { { rel = name .. ".md", abs = path } },
            "EN",
            mode,
            function()
              done = true
            end
          )
          vim.wait(1000, function()
            return done
          end)
          local written = mode == "suffix" and ("%s/%s.EN.md"):format(dir, name) or path
          H.eq(vim.inspect(bytes(written)), vim.inspect(case[2]), name .. ", " .. mode)
        end
      end
    end)
    cleanup()
    config.setup({})
    H.ok(ok, tostring(err))
  end)
end
