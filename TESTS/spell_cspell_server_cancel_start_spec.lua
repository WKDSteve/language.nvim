-- TESTS/spell_cspell_server_cancel_start_spec.lua — a check cancelled while the sidecar still starts is dropped: a second scan of the
-- buffer supersedes the first, which otherwise answered as well (the review panel opened twice).

return function(H)
  -- node, npm and the sidecar process are stand-ins: nothing is started.
  local real = {
    executable = vim.fn.executable,
    jobstart = vim.fn.jobstart,
    chansend = vim.fn.chansend,
  }
  local dir, cleanup = H.fixture("cspell-server-cancel_start")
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
    local got = {}
    local first = server.check(scope, {}, function()
      got[#got + 1] = "first"
    end)
    first.cancel()
    server.check(scope, {}, function()
      got[#got + 1] = "second"
    end)
    say({ ready = true })
    H.eq(#sent, 1, "only the check that still counts is sent")
    for _, request in ipairs(sent) do
      say({ id = request.id, issues = {} })
    end
    H.eq(table.concat(got, " "), "second", "and only that one answers")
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
