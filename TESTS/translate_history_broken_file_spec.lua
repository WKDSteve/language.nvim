-- TESTS/translate_history_broken_file_spec.lua — a history file that is valid JSON, but not a list of entries.

return function(H)
  local config = require("language.config")
  local dir, cleanup = H.fixture("translate-history-broken")
  local file = dir .. "/history.json"
  vim.fn.writefile({
    '[1, null, "x", {"input": "text", "output": ["a"]}, {"input": [2], "output": ["a"]},'
      .. ' {"input": ["gut"], "output": ["good"], "target": "EN"}]',
  }, file)
  config.setup({ translate = { history = { enable = true, max = 9, persist = true, file = file } } })
  package.loaded["language.translate.history"] = nil
  local history = require("language.translate.history")
  local ok, err = pcall(function()
    history.record({ input = { "neu" }, output = { "new" }, target = "EN" })
    local labels = vim.tbl_map(history.label, history.entries())
    H.eq(
      table.concat(labels, "; "),
      "[EN] neu → new; [EN] gut → good",
      "the usable entry stays"
    )
  end)
  package.loaded["language.translate.history"] = nil
  config.setup({})
  cleanup()
  H.ok(ok, tostring(err))
end
