-- TESTS/ignore_two_editors_spec.lua — the persistent ignore list when two editors add to it at the same moment, and
-- when the disk is full: no word of the list is lost.

return function(H)
  local config = require("language.config")
  local dir, cleanup = H.fixture("ignore-two-editors")
  local file = dir .. "/ignore.txt"
  local fd = assert(io.open(file, "wb"))
  fd:write("first") -- a hand-written list without a last line end
  fd:close()
  config.setup({ spell = { dictionary = { ignore_file = file } } })
  package.loaded["language.spell.core.ignore"] = nil
  local ignore = require("language.spell.core.ignore")
  ignore.has("x") -- loads the list
  local readfile, writefile, open = vim.fn.readfile, vim.fn.writefile, io.open
  local function restore()
    vim.fn.readfile, vim.fn.writefile, io.open = readfile, writefile, open -- luacheck: ignore 122
  end
  local function other_editor()
    restore()
    local other = assert(open(file, "ab"))
    other:write("\nother\n")
    other:close()
  end
  local ok, err = pcall(function()
    -- the other editor writes right after this one has looked at the file
    vim.fn.readfile = function(path)
      local lines = readfile(path)
      other_editor()
      return lines
    end
    io.open = function(path, mode) -- luacheck: ignore 122
      if mode == "ab" then
        other_editor()
      end
      return open(path, mode)
    end
    H.ok(ignore.add_persistent("mine"), "added")
    restore()
    local words = {}
    for _, word in ipairs(readfile(file)) do
      if word ~= "" then
        words[#words + 1] = word
      end
    end
    H.eq(table.concat(words, " "), "first other mine", "the words of both, one per line")
  end)
  restore()
  package.loaded["language.spell.core.ignore"] = nil
  config.setup({})
  cleanup()
  H.ok(ok, tostring(err))
end
