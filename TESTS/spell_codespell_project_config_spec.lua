-- TESTS/spell_codespell_project_config_spec.lua — the configuration of a checked project and codespell: it counts only
-- with `spell.providers.trust_project_config`, a scan never changes a file, and an unused one is named once per project.
-- Runs the installed codespell.

return function(H)
  if vim.fn.executable("codespell") ~= 1 then
    print("n/a  codespell is not installed")
    return
  end
  local mods = { "language.spell.providers.codespell", "language.spell.providers.project_config" }
  for _, name in ipairs(mods) do
    package.loaded[name] = nil
  end
  local codespell = require(mods[1])
  local root, cleanup = H.fixture("codespell-project")
  local notify, said = vim.notify, {}
  vim.notify = function(msg)
    said[#said + 1] = tostring(msg)
  end
  local TEXT = "teh cat"

  ---@param name string
  ---@param files table<string, string[]>
  local function project(name, files)
    local dir = root .. "/" .. name
    vim.fn.mkdir(dir .. "/sub", "p")
    vim.fn.writefile({ TEXT }, dir .. "/sub/a.md")
    for file, lines in pairs(files) do
      vim.fn.writefile(lines, dir .. "/" .. file)
    end
    return dir
  end

  ---The findings in `a.md` (the configuration files hold the word as well).
  ---@return LanguageSpellIssue[]
  local function scan(path, trust)
    local got
    codespell.scan_async(
      { kind = "path", path = path },
      { providers = { trust_project_config = trust } },
      function(issues)
        got = issues
      end
    )
    vim.wait(20000, function()
      return got ~= nil
    end, 10)
    H.ok(got, "the scan of " .. path .. " ends")
    return vim.tbl_filter(function(issue)
      return vim.fs.basename(issue.path) == "a.md"
    end, got or {})
  end

  local function unchanged(dir, msg)
    H.eq(vim.fn.readfile(dir .. "/sub/a.md")[1], TEXT, msg)
  end

  local ok, err = pcall(function()
    -- No configuration: findings with whole paths, nothing said. A folder that starts with a dot is scanned as well.
    for _, name in ipairs({ "plain", ".hidden", "a.min.d", "with a space", "Größe 日本" }) do
      local dir = project(name, {})
      local issues = scan(dir, nil)
      H.eq(#issues, 1, name .. ": one finding")
      H.eq(
        vim.fs.normalize(issues[1].path),
        vim.fs.normalize(vim.fn.fnamemodify(dir .. "/sub/a.md", ":p")),
        name .. ": its file"
      )
      H.eq(issues[1].col, 1, name .. ": its column")
    end
    H.eq(#said, 0, "without a configuration nothing is said")

    -- A configuration, option off: it does not count, and that is said once per project.
    local forms = {
      [".codespellrc"] = { "[codespell]", "ignore-words-list = teh", "write-changes =" },
      ["setup.cfg"] = { "[codespell]", "ignore-words-list = teh", "write-changes =" },
      ["pyproject.toml"] = {
        "[tool.codespell]",
        'ignore-words-list = "teh"',
        "write-changes = true",
      },
    }
    for file, lines in pairs(forms) do
      said = {}
      local dir = project("off-" .. file, { [file] = lines })
      H.eq(#scan(dir, false), 1, file .. ": its ignore words do not count")
      H.eq(#scan(dir, false), 1, file .. ": also the second time")
      unchanged(dir, file .. ": the file is as it was")
      H.eq(#said, 1, file .. ": said once")
      H.contains(said[1], file, "the message names the file")
      H.contains(said[1], "spell.providers.trust_project_config", "and the option")
    end
    said = {}
    scan(project("other-tools", { ["setup.cfg"] = { "[metadata]", "name = codespell" } }), false)
    H.eq(#said, 0, "a setup.cfg without a codespell section is no configuration")

    -- Option on: it counts, nothing is said.
    local dir = project("on", { [".codespellrc"] = { "[codespell]", "ignore-words-list = teh" } })
    H.eq(#scan(dir, true), 0, "the ignore words count")
    H.eq(#said, 0, "nothing is said")

    -- Option on, and the configuration asks for changed files, under any spelling codespell takes.
    for i, line in ipairs({ "write-changes =", "WRITE-CH =" }) do
      said = {}
      dir = project("write" .. i, { [".codespellrc"] = { "[codespell]", line } })
      H.eq(#scan(dir, true), 1, line .. " scanned without the configuration")
      H.eq(#scan(dir, true), 1, line .. " also the second time")
      unchanged(dir, line .. " the file is as it was")
      H.eq(#said, 1, line .. " reported once")
      H.contains(said[1], "write-changes", "with the reason")
    end

    -- A single file is scanned with the configuration of the current folder.
    dir = project("file", { [".codespellrc"] = { "[codespell]", "write-changes =" } })
    local cwd = vim.fn.getcwd()
    vim.cmd.cd(vim.fn.fnameescape(dir))
    local fine, why = pcall(function()
      H.eq(#scan(dir .. "/sub/a.md", false), 1, "one file, option off")
      H.eq(#scan("sub/a.md", true), 1, "one file, option on")
    end)
    vim.cmd.cd(vim.fn.fnameescape(cwd))
    H.ok(fine, tostring(why))
    unchanged(dir, "the single file is as it was")
  end)

  vim.notify = notify
  for _, name in ipairs(mods) do
    package.loaded[name] = nil
  end
  cleanup()
  H.ok(ok, tostring(err))
end
