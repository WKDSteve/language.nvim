-- TESTS/spell_cspell_server_start_timeout_spec.lua — a sidecar that never gets ready: the check that waits for it is
-- answered after a time, the process is stopped, and a ready line that comes later does not bring it back.

return function(H)
  -- node, npm and the sidecar process are stand-ins: nothing is started.
  local real = {
    executable = vim.fn.executable,
    jobstart = vim.fn.jobstart,
    chansend = vim.fn.chansend,
    jobstop = vim.fn.jobstop,
  }
  local dir, cleanup = H.fixture("cspell-server-start-timeout")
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
  local starts = 0
  vim.fn.executable = function()
    return 1
  end
  vim.fn.jobstart = function(_, opts)
    process, starts = opts, starts + 1
    return 100 + starts
  end
  vim.fn.chansend = function() end
  local stopped = {}
  vim.fn.jobstop = function(id)
    stopped[#stopped + 1] = id
  end
  local notify = vim.notify
  vim.notify = function() end
  local server = require("language.spell.providers.cspell_server")
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "one", "two", "three" })
  local scope = { kind = "buffer", bufnr = buf }

  server.START_TIMEOUT_MS = 30

  local ok, err = pcall(function()
    local got
    server.check(scope, {}, function(issues)
      got = issues
    end)
    H.eq(starts, 1, "the sidecar is started")
    vim.wait(1000, function()
      return got ~= nil
    end, 5)
    H.ok(got ~= nil, "the check is answered")
    H.eq(#got, 0, "with nothing")
    H.eq(table.concat(stopped, " "), "101", "the process is stopped")
    H.eq(server.available(), false, "and the sidecar counts as failed")
    process.on_stdout(0, { '{"ready":true}', "" })
    local late
    server.check(scope, {}, function(issues)
      late = issues
    end)
    H.ok(late ~= nil, "a late ready line does not bring it back")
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
