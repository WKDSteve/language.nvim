-- TESTS/translate_output_nomodifiable_spec.lua — `replace` and `insert` into a buffer with 'nomodifiable' (a help
-- page): a message, and the translation is in the history, where it can be fetched.

return function(H)
  H.tracked(function()
    local registry = require("language.translate.providers.registry")
    local history = require("language.translate.history")
    local resolve, record, notify = registry.resolve, history.record, vim.notify
    local said, recorded = {}, 0
    registry.resolve = function()
      return {
        name = "stub",
        translate = function(_, _, _, _, cb)
          cb(true, { "hello" })
        end,
      }
    end
    history.record = function()
      recorded = recorded + 1
    end
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.notify = function(msg)
      said[#said + 1] = tostring(msg)
    end
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "hallo" })
    vim.bo[buf].modifiable = false
    local ok, err = pcall(function()
      for _, mode in ipairs({ "replace", "insert" }) do
        require("language.translate").run("EN", {
          output = mode,
          scope = { kind = "buffer", bufnr = buf },
        })
      end
      vim.wait(200, function()
        return #said >= 2
      end)
    end)
    registry.resolve, history.record, vim.notify = resolve, record, notify
    H.ok(ok, "does not raise: " .. tostring(err))
    H.contains(said[1], "Could not write translation", "replace says so")
    H.contains(said[2], "Could not write translation", "insert, too")
    H.eq(recorded, 2, "the translations are kept in the history")
  end)
end
