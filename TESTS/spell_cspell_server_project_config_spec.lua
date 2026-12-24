-- TESTS/spell_cspell_server_project_config_spec.lua — the cspell sidecar client and the configuration of the checked
-- file's project: the option travels with every request, and what is left out without it is said once per project.

return function(H)
  -- node, npm and the sidecar process are stand-ins: nothing is started.
  local real = {
    executable = vim.fn.executable,
    jobstart = vim.fn.jobstart,
    chansend = vim.fn.chansend,
  }
  local root, cleanup = H.fixture("cspell-server-project-config")
  vim.fn.mkdir(root .. "/cspell-lib/dist", "p")
  vim.fn.writefile({ "" }, root .. "/cspell-lib/dist/index.js")
  local mods = {
    "language.util.job",
    "lib.nvim.bindings.autocmd",
    "language.spell.providers.cspell_server",
    "language.spell.providers.project_config",
  }
  local loaded = {}
  for _, name in ipairs(mods) do
    loaded[name] = package.loaded[name]
  end
  local notify, said = vim.notify, {}
  vim.notify = function(msg)
    said[#said + 1] = tostring(msg)
  end
  vim.fn.executable = function()
    return 1
  end
  local process, sent
  vim.fn.jobstart = function(_, opts)
    process = opts
    return 100
  end
  vim.fn.chansend = function(_, data)
    sent = vim.json.decode(vim.trim(data))
  end

  ---A fresh client whose sidecar reports `config`.
  local function client(config)
    for _, name in ipairs(mods) do
      package.loaded[name] = nil
    end
    package.loaded["language.util.job"] = {
      run = function(_, opts)
        opts.on_done(true, root .. "\n")
      end,
    }
    package.loaded["lib.nvim.bindings.autocmd"] = { create = function() end }
    said = {}
    local server = require("language.spell.providers.cspell_server")
    local ready = false
    return function(path, trust, answer)
      local buf = vim.api.nvim_create_buf(false, true)
      if path then
        vim.api.nvim_buf_set_name(buf, path)
      end
      local done
      server.check(
        { kind = "buffer", bufnr = buf },
        { providers = { trust_project_config = trust } },
        function()
          done = true
        end
      )
      if not ready then
        ready = true
        process.on_stdout(0, { vim.json.encode({ ready = true, config = config }), "" })
      end
      local reply = answer or { issues = {} }
      reply.id = sent.id
      process.on_stdout(0, { vim.json.encode(reply), "" })
      vim.api.nvim_buf_delete(buf, { force = true })
      H.ok(done, "the check is answered")
      return sent
    end
  end

  local ok, err = pcall(function()
    for dir, file in pairs({
      code = "cspell.config.js",
      data = "cspell.json",
      nearer = "cspell.config.mjs",
    }) do
      vim.fn.mkdir(root .. "/" .. dir .. "/sub", "p")
      vim.fn.writefile({ "" }, root .. "/" .. dir .. "/" .. file)
    end
    vim.fn.writefile({ "" }, root .. "/nearer/sub/cspell.yaml")

    local check = client("data")
    H.eq(check(root .. "/code/a.md", nil).trust, false, "without the option: not trusted")
    check(root .. "/code/a.md", false)
    check(root .. "/code/sub/b.md", false)
    H.eq(#said, 1, "a configuration that is code: said once for the project")
    H.contains(said[1], "cspell.config.js", "with its name")
    H.contains(said[1], "spell.providers.trust_project_config", "and the option")
    check(root .. "/data/a.md", false)
    check(root .. "/nearer/sub/a.md", false)
    check(nil, false)
    H.eq(#said, 1, "a plain one counts, and so does a plain one that is nearer")

    check = client("none")
    check(root .. "/data/a.md", false)
    check(root .. "/data/sub/a.md", false)
    H.eq(#said, 1, "a cspell that must not look for any: the plain one is named, once")
    H.contains(said[1], "cspell.json", "with its name")

    check = client("none")
    H.eq(check(root .. "/code/a.md", true).trust, true, "with the option: trusted")
    check(root .. "/data/a.md", true)
    H.eq(#said, 0, "and nothing is said")

    check = client("data")
    check(root .. "/data/a.md", false, { error = 'Untrusted URL: "file:///x.js"' })
    H.eq(#said, 1, "an import that was refused is reported")
    H.contains(said[1], "spell.providers.trust_project_config", "with the option")
  end)

  vim.notify = notify
  for name, f in pairs(real) do
    vim.fn[name] = f
  end
  for _, name in ipairs(mods) do
    package.loaded[name] = loaded[name]
  end
  cleanup()
  H.ok(ok, tostring(err))
end
