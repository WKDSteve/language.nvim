-- TESTS/spell_linked_folder_spec.lua — the open buffers of a folder that is reached through a link: Neovim resolves the
-- folder of a buffer's name, the path of the scope stays as it was typed.

return function(H)
  H.tracked(function()
    local dir, cleanup = H.fixture("linked-folder")
    dir = vim.fs.normalize(assert(vim.uv.fs_realpath(dir)), { expand_env = false })
    local real, link = dir .. "/real", dir .. "/link"
    vim.fn.mkdir(real, "p")
    vim.fn.mkdir(dir .. "/other", "p")
    vim.fn.writefile({ "zzqxa" }, real .. "/a.md")
    vim.fn.writefile({ "zzqxb" }, dir .. "/other/b.md")
    local linked, why = vim.uv.fs_symlink(real, link, { dir = true, junction = true })
    if not linked then
      print("n/a  this system lets the account make no link to a folder: " .. tostring(why))
      cleanup()
      return
    end
    local ok, err = pcall(function()
      local a = vim.fn.bufadd(real .. "/a.md")
      vim.fn.bufload(a)
      vim.fn.bufload(vim.fn.bufadd(dir .. "/other/b.md"))

      local native = require("language.spell.providers.native")
      for _, path in ipairs({ real, link, link .. "/" }) do
        local issues = native.scan_scope({ kind = "path", path = path }, {})
        H.eq(#issues, 1, "one issue below " .. path)
        H.eq(issues[1].word, "zzqxa", "the one of the file in it")
        H.eq(issues[1].bufnr, a, "with its buffer")
      end
    end)
    cleanup()
    H.ok(ok, tostring(err))
  end)
end
