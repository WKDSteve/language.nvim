-- TESTS/spell_link_named_buffer_spec.lua — a file opened through a link to its folder is below the real folder, and the
-- other way round. On Windows a buffer and the working directory keep the name of the link; elsewhere Neovim resolves
-- both, so every case runs twice: with the names Neovim gives here, and with the ones it gives on Windows.

return function(H)
  H.tracked(function()
    local dir, cleanup = H.fixture("link-named-buffer")
    dir = vim.fs.normalize(assert(vim.uv.fs_realpath(dir)), { expand_env = false })
    local real, link = dir .. "/real", dir .. "/link"
    vim.fn.mkdir(real .. "/sub", "p")
    vim.fn.mkdir(dir .. "/real2", "p")
    vim.fn.writefile({ "zzqxa" }, real .. "/a.md")
    vim.fn.writefile({ "zzqxs" }, real .. "/sub/s.md")
    vim.fn.writefile({ "zzqxt" }, real .. "/sub/t.md")
    vim.fn.writefile({ "zzqxb" }, dir .. "/real2/b.md")
    local linked, why = vim.uv.fs_symlink(real, link, { dir = true, junction = true })
    if not linked then
      print("n/a  this system lets the account make no link to a folder: " .. tostring(why))
      cleanup()
      return
    end
    -- a file that is a link into the folder is not in it (Windows may refuse to make one)
    local entry = vim.uv.fs_symlink(real .. "/a.md", dir .. "/real2/entry.md") ~= nil

    local native = require("language.spell.providers.native")
    local before = vim.fn.getcwd()
    local get_name, getcwd, realpath = vim.api.nvim_buf_get_name, vim.fn.getcwd, vim.uv.fs_realpath
    local function put_back()
      vim.api.nvim_buf_get_name, vim.fn.getcwd, vim.uv.fs_realpath = get_name, getcwd, realpath
      -- Windows deletes no folder a process works in
      vim.cmd.cd(vim.fn.fnameescape(before))
    end

    ---@param opened string the folder the files are opened through
    ---@param scanned string the folder that is scanned
    ---@param as_windows boolean
    local function check(opened, scanned, as_windows)
      local case = ("opened through %s, scanned %s%s"):format(
        vim.fs.basename(opened),
        vim.fs.basename(scanned),
        as_windows and ", names as on Windows" or ""
      )
      local names, bufs = {}, {}
      local files =
        { opened .. "/a.md", opened .. "/sub/s.md", opened .. "/sub/t.md", dir .. "/real2/b.md" }
      if entry and as_windows then
        files[#files + 1] = dir .. "/real2/entry.md"
      end
      for _, path in ipairs(files) do
        local buf = vim.fn.bufadd(path)
        vim.fn.bufload(buf)
        names[buf], bufs[#bufs + 1] = names[buf] or path, buf
      end
      vim.cmd.cd(vim.fn.fnameescape(scanned))
      if as_windows then
        vim.api.nvim_buf_get_name = function(buf)
          return names[buf] or get_name(buf)
        end
        vim.fn.getcwd = function()
          return scanned
        end
      end
      for _, scope in ipairs({ { kind = "path", path = scanned }, { kind = "cwd" } }) do
        local asked = {}
        vim.uv.fs_realpath = function(path, ...)
          asked[path] = (asked[path] or 0) + 1
          return realpath(path, ...)
        end
        local issues = native.scan_scope(scope, {})
        vim.uv.fs_realpath = realpath
        local words = vim.tbl_map(function(issue)
          return issue.word
        end, issues)
        table.sort(words)
        H.eq(table.concat(words, " "), "zzqxa zzqxs zzqxt", scope.kind .. ": " .. case)
        for path, times in pairs(asked) do
          H.eq(times, 1, "looked up once: " .. path)
        end
      end
      put_back()
      for _, buf in ipairs(bufs) do
        if vim.api.nvim_buf_is_valid(buf) then
          vim.api.nvim_buf_delete(buf, { force = true })
        end
      end
    end

    local ok, err = pcall(function()
      for _, as_windows in ipairs({ false, true }) do
        for _, opened in ipairs({ real, link }) do
          for _, scanned in ipairs({ real, link }) do
            check(opened, scanned, as_windows)
          end
        end
      end
    end)
    put_back()
    if not vim.uv.fs_unlink(link) then
      vim.uv.fs_rmdir(link)
    end
    cleanup()
    H.ok(ok, tostring(err))
  end)
end
