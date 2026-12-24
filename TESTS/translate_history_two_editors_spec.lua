-- TESTS/translate_history_two_editors_spec.lua — two Neovims that share a persisted history file keep each other's
-- entries. Two instances of the module stand for them.

return function(H)
  local config = require("language.config")
  local json = require("lib.nvim.fs.json")
  local dir, cleanup = H.fixture("translate-history-two")
  local file = dir .. "/history.json"
  config.setup({ translate = { history = { enable = true, max = 9, persist = true, file = file } } })
  local function editor()
    package.loaded["language.translate.history"] = nil
    local history = require("language.translate.history")
    history.entries()
    return history
  end
  local function add(history, word)
    history.record({ input = { word }, output = { word:upper() }, target = "EN" })
  end
  local function on_disk()
    return table.concat(
      vim.tbl_map(function(e)
        return e.input[1]
      end, assert(json.read(file))),
      " "
    )
  end
  local write = json.write
  local ok, err = pcall(function()
    local one, two = editor(), editor()
    add(one, "a")
    add(two, "b")
    add(one, "c")
    H.eq(on_disk(), "c b a", "the entries of both")
    two.clear()
    add(one, "d")
    H.eq(on_disk(), "d", "a cleared list stays cleared")

    json.write = function()
      return false, "no space left"
    end
    add(one, "e")
    json.write = write
    add(one, "f")
    H.eq(on_disk(), "f e d", "an entry that could not be written is written with the next one")
  end)
  json.write = write
  package.loaded["language.translate.history"] = nil
  config.setup({})
  cleanup()
  H.ok(ok, tostring(err))
end
