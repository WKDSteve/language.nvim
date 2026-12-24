-- TESTS/spell_cspell_server_restart_spec.lua — a sidecar killed in the middle of a line is replaced by a new one that works.

return function(H)
  -- node, npm and the sidecar process are stand-ins: nothing is started.
  local real = {
    executable = vim.fn.executable,
    jobstart = vim.fn.jobstart,
    chansend = vim.fn.chansend,
  }
  local dir, cleanup = H.fixture("cspell-server-restart")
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
  local notify = vim.notify
  vim.notify = function() end
  local server = require("language.spell.providers.cspell_server")
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "one", "two", "three" })
  local scope = { kind = "buffer", bufnr = buf }

  local ok, err = pcall(function()
    server.check(scope, {}, function() end)
    say({ ready = true })
    process.on_stdout(0, { '{"id":1,"issu' })
    process.on_exit(0, 137)

    local got
    server.check(scope, {}, function(issues)
      got = issues
    end)
    H.eq(starts, 2, "the next check starts a new sidecar")
    say({ ready = true })
    H.eq(#sent, 2, "whose ready line is understood")
    say({ id = sent[2].id, issues = { { word = "one", lnum = 1, col = 1, end_col = 4 } } })
    H.eq(got and #got, 1, "and which answers")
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
