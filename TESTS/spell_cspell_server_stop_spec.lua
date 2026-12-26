-- TESTS/spell_cspell_server_stop_spec.lua — the sidecar is stopped without `jobstop` on Windows, which there also
-- ends processes that have nothing to do with the job (same parent pid). Both ways: the start timeout and Neovim's exit.

return function(H)
  local real = {
    executable = vim.fn.executable,
    jobstart = vim.fn.jobstart,
    jobstop = vim.fn.jobstop,
  }
  local dir, cleanup = H.fixture("cspell-server-stop")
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
  local on_leave ---@type function
  package.loaded["lib.nvim.bindings.autocmd"] = {
    create = function(_, cb)
      on_leave = cb
    end,
  }
  -- The sidecar is a real process of this spec: an idle Neovim stands in for node.
  local jid ---@type integer
  local process ---@type table
  vim.fn.executable = function()
    return 1
  end
  vim.fn.jobstart = function(_, opts)
    process = opts
    jid = real.jobstart({ vim.v.progpath, "--clean", "--headless" }, { on_exit = opts.on_exit })
    return jid
  end
  local stopped = 0
  vim.fn.jobstop = function(id)
    stopped = stopped + 1
    return real.jobstop(id)
  end
  local notify = vim.notify
  vim.notify = function() end
  local config = require("language.config")
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "one" })
  local scope = { kind = "buffer", bufnr = buf }
  local expected = vim.fn.has("win32") == 1 and 0 or 1

  local function gone()
    return vim.fn.jobwait({ jid }, 0)[1] ~= -1
  end

  local ok, err = pcall(function()
    config.setup({})
    local server = require("language.spell.providers.cspell_server")
    server.START_TIMEOUT_MS = 30
    local got
    server.check(scope, config.get().spell, function(issues)
      got = issues
    end)
    H.ok(
      vim.wait(5000, function()
        return got ~= nil and gone()
      end, 5),
      "a sidecar that never gets ready is stopped"
    )
    H.eq(stopped, expected, "jobstop calls after the start timeout")

    package.loaded["language.spell.providers.cspell_server"] = nil
    server = require("language.spell.providers.cspell_server")
    stopped, got = 0, nil
    server.check(scope, config.get().spell, function(issues)
      got = issues
    end)
    process.on_stdout(0, { '{"ready":true}', "" })
    H.ok(not gone(), "the sidecar runs until Neovim leaves")
    on_leave()
    H.ok(vim.wait(5000, gone, 5), "it is stopped on exit")
    H.eq(stopped, expected, "jobstop calls on exit")
  end)

  config.setup({})
  vim.notify = notify
  for name, f in pairs(real) do
    vim.fn[name] = f
  end
  if jid and not gone() then
    vim.fn.jobstop(jid)
  end
  for _, name in ipairs(mods) do
    package.loaded[name] = loaded[name]
  end
  vim.api.nvim_buf_delete(buf, { force = true })
  cleanup()
  H.ok(ok, tostring(err))
end
