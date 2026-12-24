-- TESTS/spell_cspell_server_error_reply_spec.lua — a check that failed inside the sidecar is answered, and said once: it must not
-- look like a text without mistakes.

return function(H)
  -- node, npm and the sidecar process are stand-ins: nothing is started.
  local real = {
    executable = vim.fn.executable,
    jobstart = vim.fn.jobstart,
    chansend = vim.fn.chansend,
  }
  local dir, cleanup = H.fixture("cspell-server-error_reply")
  vim.fn.mkdir(dir .. "/cspell-lib/dist", "p")
  vim.fn.writefile({ "" }, dir .. "/cspell-lib/dist/index.js")
  local mods =
    { "language.util.job", "lib.nvim.bindings.autocmd", "language.spell.providers.cspell_server" }
  local loaded = {}
  for _, name in ipairs(mods) do
    loaded[name] = package.loaded[name]
    package.loaded[name] = nil
  end
  package.loaded["language.util.job"] = {
    run = function(_, opts)
      opts.on_done(true, dir .. "\n")
    end,
  }
  package.loaded["lib.nvim.bindings.autocmd"] = { create = function() end }
  local process ---@type table  the options of the last start
  local starts, sent = 0, {}
  vim.fn.executable = function()
    return 1
  end
  vim.fn.jobstart = function(_, opts)
    process, starts = opts, starts + 1
    return 100 + starts
  end
  vim.fn.chansend = function(_, data)
    sent[#sent + 1] = vim.json.decode(vim.trim(data))
  end
  local function say(msg)
    process.on_stdout(0, { vim.json.encode(msg), "" })
  end
  local notify, said = vim.notify, {}
  vim.notify = function(msg)
    said[#said + 1] = tostring(msg)
  end
  local server = require("language.spell.providers.cspell_server")
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "one", "two", "three" })
  local scope = { kind = "buffer", bufnr = buf }

  local ok, err = pcall(function()
    local got = 0
    for i = 1, 2 do
      server.check(scope, {}, function(issues)
        H.eq(#issues, 0, "nothing found")
        got = got + 1
      end)
      if i == 1 then
        say({ ready = true })
      end
    end
    say({ id = sent[1].id, error = "Cannot read the dictionary" })
    H.contains(table.concat(said, "\n"), "Cannot read the dictionary", "the reason is said")
    process.on_stdout(0, { ('{"id":%d,"issues":null}'):format(sent[2].id), "" })
    H.eq(got, 2, "both checks are answered")
    H.eq(#said, 1, "one message, not one per scan")
  end)

  vim.notify = notify
  for name, f in pairs(real) do
    vim.fn[name] = f
  end
  for _, name in ipairs(mods) do
    package.loaded[name] = loaded[name]
  end
  vim.api.nvim_buf_delete(buf, { force = true })
  cleanup()
  H.ok(ok, tostring(err))
end
