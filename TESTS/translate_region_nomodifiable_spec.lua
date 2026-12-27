-- TESTS/translate_region_nomodifiable_spec.lua — a character-wise replacement in a buffer with 'nomodifiable': a
-- message, and the translation is in the history, like that of a line range.

return function(H)
  local registry = require("language.translate.providers.registry")
  local history = require("language.translate.history")
  require("language.config").setup({})
  local resolve, record, notify = registry.resolve, history.record, vim.notify
  local said, recorded = {}, {}
  registry.resolve = function()
    return {
      name = "stub",
      translate = function(_, _, _, _, cb)
        cb(true, { "hello" })
      end,
    }
  end
  history.record = function(entry)
    recorded[#recorded + 1] = entry
  end
  vim.notify = function(msg)
    said[#said + 1] = tostring(msg)
  end
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "hallo welt" })
  vim.bo[buf].modifiable = false

  local ok, err = pcall(
    require("language.translate").run_region,
    "EN",
    { bufnr = buf, sr = 0, sc = 0, er = 0, ec = 5, output = "replace" }
  )
  vim.wait(200, function()
    return #recorded > 0
  end)
  registry.resolve, history.record, vim.notify = resolve, record, notify
  vim.api.nvim_buf_delete(buf, { force = true })

  H.ok(ok, "does not raise: " .. tostring(err))
  H.contains(said[1], "Could not write translation", "it says so")
  H.eq(#recorded, 1, "the translation is kept in the history")
  H.eq(recorded[1].output[1], "hello", "as the engine answered")
end
