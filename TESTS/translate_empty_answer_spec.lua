-- TESTS/translate_empty_answer_spec.lua — an engine that answers with nothing (an empty list, blank lines) has
-- failed: `:TranslateReplace` must leave the text alone instead of replacing it with nothing.

return function(H)
  H.tracked(function()
    local config = require("language.config")
    config.setup({ translate = { engine = "custom", fallback = {}, history = { enable = false } } })
    local answer
    config.get().translate.custom = {
      cmd = function()
        return { "engine" }
      end,
      parse = function()
        return answer
      end,
    }
    local system, said, notify = vim.system, {}, vim.notify
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.system = function(_, _, on_exit)
      on_exit({ code = 0, signal = 0, stdout = "", stderr = "" })
      return { kill = function() end }
    end
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.notify = function(msg)
      said[#said + 1] = tostring(msg)
    end
    local buf = vim.api.nvim_create_buf(false, true)
    local ok, err = pcall(function()
      for name, result in pairs({ list = {}, line = { "" }, blanks = { " ", "", "" } }) do
        answer = result
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "eins", "zwei" })
        said = {}
        require("language.translate").run("EN", {
          output = "replace",
          scope = { kind = "buffer", bufnr = buf },
        })
        vim.wait(200, function()
          return #said > 0
        end)
        H.eq(
          table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "|"),
          "eins|zwei",
          "the text stays (" .. name .. ")"
        )
        H.contains(table.concat(said, "\n"), "empty translation", "and the reason is said")
      end
    end)
    vim.system, vim.notify = system, notify
    config.setup({})
    H.ok(ok, tostring(err))
  end)
end
