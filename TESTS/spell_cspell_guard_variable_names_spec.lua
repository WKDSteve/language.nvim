-- TESTS/spell_cspell_guard_variable_names_spec.lua — a folder of a project may be named like a variable (`$NAME`). The
-- cspell guard looks into that folder, not into the one the name would expand to.

return function(H)
  local guard = require("language.spell.providers.cspell_guard")
  local dir, cleanup = H.fixture("cspell-guard-variable-names")
  local before = vim.env.LANGSPEC
  vim.env.LANGSPEC = "other"

  local function put(name, text)
    vim.fn.mkdir(vim.fs.dirname(dir .. "/" .. name, { expand_env = false }), "p")
    local fd = assert(io.open(dir .. "/" .. name, "wb"))
    fd:write(text)
    fd:close()
  end
  local function check(from, below)
    local done, found = false, nil
    guard.check(from, below, function(path)
      done, found = true, path
    end)
    H.ok(
      vim.wait(5000, function()
        return done
      end),
      "answered"
    )
    return found
  end

  local ok, err = pcall(function()
    put("tree/$LANGSPEC/cspell.json", '{ "import": "./hook.js" }')
    put("tree/other/cspell.json", "{}")
    H.ok(check({ dir .. "/tree" }, dir .. "/tree"), "looking down finds the one that runs code")

    put("up/$LANGSPEC/cspell.config.js", "")
    H.ok(check({ dir .. "/up/$LANGSPEC" }, nil), "and looking up starts in the folder itself")
  end)

  vim.env.LANGSPEC = before
  cleanup()
  H.ok(ok, tostring(err))
end
