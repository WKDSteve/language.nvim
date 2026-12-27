-- TESTS/scope_literal_path_spec.lua — a `path=` or Office file name that exists as typed is that file, also when it
-- holds `$NAME` or `%NAME%` of a variable that is set: nothing is expanded into the name of another file.

return function(H)
  local dir, cleanup = H.fixture("scope-literal-path")
  local scope = require("language.scope")
  require("language.config").setup({})
  local before = vim.env.LANGSPEC
  vim.env.LANGSPEC = "other"

  local office = require("language.translate.office")
  local translate_file = office.translate_file
  local got
  office.translate_file = function(path, _, _, cb)
    got = path
    cb(false, "cancelled")
    return { cancel = function() end }
  end
  local notify = vim.notify
  vim.notify = function() end

  local function path_of(token)
    return (scope.parse({ "path=" .. token })).path
  end

  local ok, err = pcall(function()
    for _, name in ipairs({ "price$LANGSPEC.md", "rate%LANGSPEC%.md", "deck$LANGSPEC.pptx" }) do
      vim.fn.writefile({ "x" }, dir .. "/" .. name)
    end
    local dollar, percent = dir .. "/price$LANGSPEC.md", dir .. "/rate%LANGSPEC%.md"
    H.eq(path_of(dollar), dollar, "an existing name with $ is taken as it is")
    H.eq(path_of(percent), percent, "and one with %")
    H.eq(path_of(dir .. "/no-$LANGSPEC.md"), dir .. "/no-other.md", "else the variable counts")

    require("language.bindings.usrcmds").setup()
    local deck = dir .. "/deck$LANGSPEC.pptx"
    vim.cmd({ cmd = "TranslateOffice", args = { deck, "de" } })
    H.eq(got, deck, ":TranslateOffice takes the existing file")
    vim.cmd({ cmd = "TranslateOffice", args = { dir .. "/$LANGSPEC.pptx", "de" } })
    H.eq(got, dir .. "/other.pptx", "and expands a name that is no file")
  end)

  office.translate_file = translate_file
  vim.notify = notify
  vim.env.LANGSPEC = before
  cleanup()
  H.ok(ok, tostring(err))
end
