-- TESTS/spell_cspell_server_check_timeout_spec.lua — `spell.providers.cspell_server.timeout_ms` is the guard of one
-- check: a sidecar that never answers is given up after that time, and setup() refuses a value no timer takes.

return function(H)
  -- node, npm and the sidecar process are stand-ins: nothing is started.
  local real = {
    executable = vim.fn.executable,
    jobstart = vim.fn.jobstart,
    chansend = vim.fn.chansend,
    jobstop = vim.fn.jobstop,
  }
  local dir, cleanup = H.fixture("cspell-server-check-timeout")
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
  vim.fn.executable = function()
    return 1
  end
  vim.fn.jobstart = function(_, opts)
    process = opts
    return 101
  end
  vim.fn.chansend = function() end
  vim.fn.jobstop = function() end
  local notify = vim.notify
  vim.notify = function() end
  local server = require("language.spell.providers.cspell_server")
  local config = require("language.config")
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "one" })
  local scope = { kind = "buffer", bufnr = buf }

  local ok, err = pcall(function()
    config.setup({})
    H.eq(config.get().spell.providers.cspell_server.timeout_ms, 6000, "the default")

    config.setup({ spell = { providers = { cspell_server = { timeout_ms = 30 } } } })
    local got
    server.check(scope, config.get().spell, function(issues)
      got = issues
    end)
    process.on_stdout(0, { '{"ready":true}', "" })
    H.ok(got == nil, "the check waits for the sidecar")
    vim.wait(2000, function()
      return got ~= nil
    end, 5)
    H.ok(got ~= nil, "it is given up after the configured time")
    H.eq(#got, 0, "with nothing")

    for _, bad in ipairs({ 0, -1, 1.5, "30", false }) do
      local took =
        pcall(config.setup, { spell = { providers = { cspell_server = { timeout_ms = bad } } } })
      H.eq(took, false, "setup() refuses timeout_ms = " .. vim.inspect(bad))
    end
  end)

  config.setup({})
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
