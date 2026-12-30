-- TESTS/spell_cspell_cli_guard_spec.lua — the cspell command line tool is only started without
-- `spell.providers.trust_project_config` where no configuration lets it run code. The start is recorded, not made.

return function(H)
  local root, cleanup = H.fixture("cspell-cli-guard")
  local mods = {
    "language.util.job",
    "language.spell.providers.cspell",
    "language.spell.providers.cspell_guard",
  }
  local loaded = {}
  for _, name in ipairs(mods) do
    loaded[name] = package.loaded[name]
    package.loaded[name] = nil
  end
  local starts = {}
  package.loaded["language.util.job"] = {
    run = function(argv, opts)
      starts[#starts + 1] = { argv = argv, env = opts.env }
      opts.on_done(true, "", "")
      return { cancel = function() end }
    end,
  }
  local executable, notify, said = vim.fn.executable, vim.notify, {}
  vim.fn.executable = function()
    return 1
  end
  vim.notify = function(msg)
    said[#said + 1] = tostring(msg)
  end
  local cspell = require("language.spell.providers.cspell")

  local count = 0
  ---@param files table<string, string>  path below the project = its text
  ---@return string dir
  local function project(files)
    count = count + 1
    local dir = root .. "/p" .. count
    vim.fn.mkdir(dir, "p")
    for name, text in pairs(files) do
      vim.fn.mkdir(vim.fs.dirname(dir .. "/" .. name), "p")
      local file = assert(io.open(dir .. "/" .. name, "wb"))
      file:write(text)
      file:close()
    end
    return dir
  end

  ---@return boolean started
  local function scan(path, trust)
    starts, said = {}, {}
    local done
    cspell.scan_async(
      { kind = "path", path = path },
      { providers = { trust_project_config = trust } },
      function()
        done = true
      end
    )
    vim.wait(20000, function()
      return done
    end, 5)
    H.ok(done, "the scan of " .. path .. " ends")
    return #starts == 1
  end

  local function refused(files, named, what)
    local dir = project(files)
    H.falsy(scan(dir, false), what .. ": not started")
    H.eq(#said, 1, what .. ": said")
    H.contains(said[1], named, what .. ": with the file")
    H.contains(said[1], "spell.providers.trust_project_config", what .. ": and the option")
    H.ok(scan(dir, true), what .. ": started with the option")
    H.eq(#said, 0, what .. ": nothing to say then")
    return dir
  end

  local function allowed(files, what)
    H.ok(scan(project(files), false), what .. ": started")
    H.eq(#said, 0, what .. ": nothing said")
  end

  local ok, err = pcall(function()
    allowed({ ["a.md"] = "text" }, "no configuration")
    local argv = table.concat(starts[1].argv, " ")
    H.contains(argv, "--exclude=**/node_modules/**", "what is not looked at is not scanned")
    H.contains(argv, "--no-cache", "a scan writes no cache file")
    H.ok(scan(project({}), true), "started with the option")
    H.excludes(
      table.concat(starts[1].argv, " "),
      "--no-cache",
      "the project's cache setting counts"
    )
    H.ok(scan(project({}), false), "started without the option")
    H.eq(starts[1].env and starts[1].env.CSPELL_TRUST_LEVEL, "zero", "cspell itself is asked too")

    -- A file cspell would run: in the project, below it, above it.
    refused({ ["cspell.config.js"] = "" }, "cspell.config.js", "in the project")
    refused({ [".cspell.config.mts"] = "" }, ".cspell.config.mts", "TypeScript")
    refused({ ["a/b/.config/cspell.config.cjs"] = "" }, "cspell.config.cjs", "below")
    local dir = project({ ["cspell.config.mjs"] = "", ["sub/deep/a.md"] = "" })
    H.falsy(scan(dir .. "/sub/deep", false), "above: not started")
    H.contains(said[1], "cspell.config.mjs", "above: with the file")
    H.falsy(scan(dir .. "/sub/deep/a.md", false), "a single file: not started")
    allowed({
      ["node_modules/x/cspell.config.js"] = "",
      ["a/node_modules/x/cspell.config.js"] = "",
      [".git/cspell.config.js"] = "",
      ["src/cspell.test.js"] = "",
    }, "node_modules, .git and other names")
    vim.fn.mkdir(root .. "/elsewhere", "p")
    vim.fn.writefile({ "" }, root .. "/elsewhere/cspell.config.js")
    dir = project({ ["a.md"] = "" })
    if vim.uv.fs_symlink(root .. "/elsewhere", dir .. "/link", { dir = true }) then
      vim.uv.fs_symlink(dir, dir .. "/loop", { dir = true })
      H.falsy(scan(dir, false), "a linked folder is looked at, a loop ends")

      -- Loops that lead back over two links end as well.
      dir = project({ ["a/x.md"] = "", ["b/x.md"] = "" })
      vim.uv.fs_symlink(dir .. "/b", dir .. "/a/to-b", { dir = true })
      vim.uv.fs_symlink(dir .. "/a", dir .. "/b/to-a", { dir = true })
      H.ok(scan(dir, false), "two folders that link to each other")

      -- A folder that is left out under one name is still scanned under another.
      dir = project({ ["a.md"] = "" })
      vim.uv.fs_symlink(root .. "/elsewhere", dir .. "/node_modules", { dir = true })
      vim.uv.fs_symlink(root .. "/elsewhere", dir .. "/src", { dir = true })
      H.falsy(scan(dir, false), "a second link to a folder that is left out")

      -- One file under two names: each has the imports of its own folder.
      local import = '{ "import": ["./base.json"] }'
      for _, order in ipairs({ { "a", "b" }, { "b", "a" } }) do
        dir = project({
          ["shared.json"] = import,
          [order[1] .. "/base.json"] = "{}",
          [order[2] .. "/base.json"] = '{ "import": ["./x.js"] }',
        })
        for _, name in ipairs(order) do
          vim.uv.fs_symlink(dir .. "/shared.json", dir .. "/" .. name .. "/cspell.json")
        end
        H.falsy(scan(dir, false), "a linked configuration is judged where it is read")
      end
    end

    -- Plain ones.
    allowed({
      ["cspell.json"] = '{ "words": ["import"], "import": ["./more/base.json"], "usePnP": false }',
      ["more/base.json"] = '{ "import": [] }',
      ["package.json"] = '{ "name": "x", "import": "y", "reporters": ["z"] }',
      ["a/cspell.yaml"] = "# import\nimport:\n  - ../cspell.json\nwords:\n  - abc\n",
      ["b/cspell.yml"] = "import: ['../cspell.json']\r\nwords: [abc]\r\n",
      ["c/cspell.jsonc"] = '{\n  // words\n  "import": [\n    "../cspell.json"\n  ],\n  "words": []\n}',
      ["d/cspell.config.toml"] = 'import = ["../cspell.json"]\nwords = ["abc"]\n',
    }, "plain configurations")
    local regex = [["/https?:\\/\\/\\S+/", "// x"]]
    allowed({
      ["cspell.json"] = '{ "$schema": "https://localhost/s.json", "words": ["a:b", "//c"], "ignoreRegExpList": ['
        .. regex
        .. '], "dictionaryDefinitions": [{ "name": "a", "path": "./a.txt" }, { "path": "/a/b.txt" }] }',
      ["a/cspell.jsonc"] = '{\n  // see https://localhost\n  /* "import" */ "ignoreRegExpList": ['
        .. regex
        .. ',],\n  "dictionaryDefinitions": [{ "path": "../a.txt" }],\n}',
      ["b/cspell.yaml"] = table.concat({
        "# yaml-language-server: $schema=https://localhost/s.json",
        "$schema: https://localhost/s.json",
        "dictionaryDefinitions:",
        "  - name: a",
        "    path: ./a.txt",
        "ignoreRegExpList:",
        "  - /https?:\\/\\/\\S+/",
        "ignorePaths:",
        "  - '**/build/**'",
      }, "\n"),
    }, "local dictionaries, and addresses where they are only text")
    allowed({
      ["a/cspell.json"] = '{ "import": ["../b/cspell.json"] }',
      ["b/cspell.json"] = '{ "import": ["../a/cspell.json"] }',
    }, "imports in a circle")
    allowed({ ["package.json"] = "{ not json" }, "a package.json that has nothing to do with it")

    for name, text in pairs({
      ["cspell.json"] = {
        '{ "import": ["./x.js"] }',
        '{ "import": "./x.js" }',
        '{ "\\u0069mport": ["./x.js"] }',
        '{ "import": ["some-package"] }',
        '{ "import": ["./gone.json"] }',
        '{ "import": ["./nested.json"] }',
        '{ "overrides": [{ "import": ["./x.js"] }] }',
        '{ "reporters": ["./x.js"] }',
        '{ "usePnP": true }',
        '{ "pnpFiles": [".pnp.cjs"] }',
        '{ /* c */ "import" /* c */ : ["./x.js"] }',
        '{ // c\r "import": ["./x.js"] }',
        '{ // c\226\128\168 "import": ["./x.js"] }',
        '{ "words": ["// c"], "import": ["./x.js"], }',
        "{ 'import': ['./x.js'] }",
        '{ "import": ["./remote.json"] }',
        '{ "import": ["https://localhost/a.json"] }',
        '{ "dictionaryDefinitions": [{ "name": "a", "path": "http://localhost/a" }] }',
        '{ "dictionaryDefinitions": [{ "name": "a", "path": "HTTPS:localhost/a" }] }',
        '{ "dictionaryDefinitions": [{ "name": "a", "path": "./${env:A}" }] }',
        '{ "dictionaryDefinitions": [{ "name": "a", "path": "\\\\\\\\localhost\\\\a" }] }',
        '{ "dictionaryDefinitions": [{ "name": "a", "path": "\\/\\/localhost/a" }] }',
        '{ "dictionaryDefinitions": [{ "name": "a", "path": "/\\t/localhost/a" }] }',
        '{ "dictionaryDefinitions": [{ "name": "a", "btrie": "//localhost/a" }] }',
        '{ "overrides": [{ "dictionaryDefinitions": [{ "path": "//localhost/a" }] }] }',
        '{ "languageSettings": [{ "dictionaryDefinitions": [{ "path": "//localhost/a" }] }] }',
        '{ "cache": { "cacheLocation": "//localhost/a" } }',
        '{ "somethingNew": "https://localhost/a" }',
      },
      ["package.json"] = {
        '{ "cspell": { "import": ["./x.js"] } }',
        '{ "cspell": { "import": ["./x.js"] }, }',
        '{ "cspell": { "dictionaryDefinitions": [{ "path": "//localhost/a" }] } }',
      },
      ["cspell.yaml"] = {
        "import: ./x.js",
        "import:\n  - ./x.js",
        "import:\n  - ./fine.json\n  # more\n  - ./x.js",
        "import:\n  - ./fine.json\n    x.js\n",
        "import: ./fine.json\n  x.js\n",
        "? import\n: ./x.js",
        '"\\x69mport": ./x.js',
        "words: &w ./x.js\nimport: *w",
        "{ import: [./x.js] }",
        "reporters:\n  - ./x.js",
        "words: []\rimport: ./x.js",
        "dictionaryDefinitions:\n  - name: a\n    path: http://localhost/a",
        "dictionaryDefinitions:\n  - name: a\n    path: https:localhost/a",
        "dictionaryDefinitions:\n  - name: a\n    path: ./${env:A}",
        "dictionaryDefinitions:\n  - name: a\n    path: //localhost/a",
        "dictionaryDefinitions:\n  - name: a\n    path: \\\\localhost\\a",
        "dictionaryDefinitions:\n  - name: a\n    path: '/\\localhost/a'",
        'dictionaryDefinitions:\n  - name: a\n    path: "\\/\\/localhost/a"',
        "dictionaryDefinitions:\n  - name: a\n    path: /\t/localhost/a",
        'dictionaryDefinitions: [{"name":"a","path"://localhost/a}]',
        "import:\n  - ./remote.json",
      },
      ["cspell.config.toml"] = {
        'import = ["./x.js"]',
        "usePnP = true",
        '[[dictionaryDefinitions]]\npath = "https://localhost/a"',
        "[[dictionaryDefinitions]]\npath='//localhost/a'",
      },
    }) do
      for _, one in ipairs(text) do
        refused({
          [name] = one,
          ["x.js"] = "",
          ["fine.json"] = "{}",
          ["nested.json"] = '{ "import": ["./x.js"] }',
          ["remote.json"] = '{ "dictionaryDefinitions": [{ "path": "//localhost/a" }] }',
        }, name, name .. " with " .. one)
      end
    end
    -- cspell decodes UTF-16, also without a byte order mark.
    local wide = ('{ "cspell": { "import": ["./x.js"] } }'):gsub(".", "%0\0")
    for mark, text in pairs({ ["\255\254"] = wide, [""] = wide, ["\254\255\0"] = wide:sub(1, -2) }) do
      refused(
        { ["package.json"] = mark .. text, ["x.js"] = "" },
        "package.json",
        "UTF-16 with a mark of " .. #mark .. " bytes"
      )
    end
    dir = project({ ["x.js"] = "" })
    if vim.uv.fs_symlink(dir .. "/x.js", dir .. "/cspell.json") then
      H.falsy(scan(dir, false), "a link to code is not judged by its name")
    end
    allowed({ ["cspell.yaml/a.md"] = "" }, "a folder of that name")

    -- A network share: its paths keep their two slashes, and nothing is looked for above it. The drive this runs on
    -- is reached as a share of this machine, where that is allowed.
    local guard = require("language.spell.providers.cspell_guard")
    local function first_hit(from, below)
      local ended, hit
      guard.check({ from }, below, function(path)
        ended, hit = true, path
      end)
      vim.wait(20000, function()
        return ended
      end, 5)
      H.ok(ended, "the look from " .. from .. " ends")
      return hit
    end
    local share = vim.fs.normalize(root):gsub("^(%a):", "//localhost/%1$")
    if vim.fn.has("win32") == 1 and vim.uv.fs_stat(share) then
      local top = assert(share:match("^//[^/]+/[^/]+"))
      dir = share .. project({ ["cspell.config.js"] = "", ["p/a.md"] = "" }):sub(#root + 1)
      H.contains(first_hit(dir .. "/p", nil) or "", dir, "above a folder on a share: found")
      dir = share .. project({ ["sub/cspell.config.js"] = "" }):sub(#root + 1)
      H.contains(first_hit(top, dir) or "", dir, "below a folder on a share: found")
      dir = share .. project({ ["sub/a.md"] = "" }):sub(#root + 1)
      H.eq(first_hit(top, dir), nil, "a clean one")
    else
      print("n/a  this drive cannot be reached as a network share")
    end
    if vim.fn.has("win32") == 1 then
      local config = require("language.spell.providers.project_config")
      H.eq(config.above("//server/share/a"), "//server/share", "up to the share")
      H.eq(config.above("//server/share"), nil, "and not to the server")
    end
    -- The same with the two answers `vim.fs.dirname` gives on Windows: 0.13 ends a share with a slash, 0.12 does not.
    do
      local config = require("language.spell.providers.project_config")
      local has, dirname = vim.fn.has, vim.fs.dirname
      local answer
      vim.fn.has = function(what)
        return what == "win32" and 1 or has(what)
      end
      vim.fs.dirname = function()
        return answer
      end
      local ups = {}
      for _, case in ipairs({
        { "//server/share/a", "//server/share/" },
        { "//server/share/a", "//server/share" },
        { "//server/share/a/b", "//server/share/a" },
        { "C:/a", "C:/" },
      }) do
        answer = case[2]
        ups[#ups + 1] = config.above(case[1])
      end
      vim.fn.has, vim.fs.dirname = has, dirname
      H.eq(ups[1], "//server/share", "a share without the slash of 0.13")
      H.eq(ups[2], "//server/share", "a share as 0.12 gives it")
      H.eq(ups[3], "//server/share/a", "a folder on a share")
      H.eq(ups[4], "C:/", "a drive keeps its slash")
    end

    -- A slow drive: between two looks at it the editor gets its turn.
    local lstat, looks = vim.uv.fs_lstat, 0
    vim.uv.fs_lstat = function(...)
      looks = looks + 1
      vim.uv.sleep(2)
      return lstat(...)
    end
    guard.STEP_MS = 1
    local waiting = guard.check({ project({ ["a.md"] = "" }) }, nil, function() end)
    vim.uv.fs_lstat = lstat
    waiting.cancel()
    guard.STEP_MS = 10
    H.ok(looks <= 2, "one look, then the editor: " .. looks)

    -- Too deep to look through.
    guard.MAX_DEPTH = 2
    refused({ ["a/b/c/d/e.md"] = "" }, "a/b/c", "nested too deeply")
    guard.MAX_DEPTH = 20

    -- Cancelled while it looks: neither a start nor an answer.
    guard.STEP_MS = 0
    starts = {}
    local answered = false
    local scanning = cspell.scan_async(
      { kind = "path", path = project({ ["a/b/c/d.md"] = "" }) },
      {},
      function()
        answered = true
      end
    )
    scanning.cancel()
    vim.wait(100)
    H.eq(#starts, 0, "cancelled: not started")
    H.falsy(answered, "cancelled: not answered")
  end)

  vim.notify = notify
  vim.fn.executable = executable
  for _, name in ipairs(mods) do
    package.loaded[name] = loaded[name]
  end
  cleanup()
  H.ok(ok, tostring(err))
end
