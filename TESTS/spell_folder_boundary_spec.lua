-- TESTS/spell_folder_boundary_spec.lua — the open buffers of a folder are those below it, not those of a folder whose
-- name merely begins the same (proj and proj2); a root has everything below it.

return function(H)
  H.tracked(function()
    local dir, cleanup = H.fixture("folder-boundary")
    dir = vim.fs.normalize(assert(vim.uv.fs_realpath(dir)), { expand_env = false })
    local before = vim.fn.getcwd()
    for name, word in pairs({ proj = "zzqxa", proj2 = "zzqxb" }) do
      vim.fn.mkdir(dir .. "/" .. name, "p")
      vim.fn.writefile({ word }, dir .. "/" .. name .. "/a.md")
    end
    local native = require("language.spell.providers.native")

    ---@param scope table
    ---@return string  the words found, sorted; only those of this spec
    local function words(scope)
      local out = {}
      for _, issue in ipairs(native.scan_scope(scope, {})) do
        if vim.startswith(issue.word, "zzqx") then
          out[#out + 1] = issue.word
        end
      end
      table.sort(out)
      return table.concat(out, " ")
    end

    local linked, why
    local ok, err = pcall(function()
      for _, name in ipairs({ "proj", "proj2" }) do
        vim.fn.bufload(vim.fn.bufadd(dir .. "/" .. name .. "/a.md"))
      end
      local function path(p)
        return words({ kind = "path", path = p })
      end
      H.eq(path(dir .. "/proj"), "zzqxa", "a folder")
      H.eq(path(dir .. "/proj/"), "zzqxa", "with a slash behind it")
      H.eq(path(dir .. "/proj2"), "zzqxb", "the other one")
      H.eq(path(dir), "zzqxa zzqxb", "the folder above both")
      H.eq(path(dir .. "/proj/a.md"), "zzqxa", "a single file")
      H.eq(path(dir:match("^%a:/") or "/"), "zzqxa zzqxb", "a root has everything below it")
      vim.cmd.cd(vim.fn.fnameescape(dir .. "/proj"))
      H.eq(words({ kind = "cwd" }), "zzqxa", "the cwd")
      vim.cmd.cd(vim.fn.fnameescape(before))

      local link = dir .. "/link"
      linked, why = vim.uv.fs_symlink(dir .. "/proj", link, { dir = true, junction = true })
      if linked then
        H.eq(path(link), "zzqxa", "a folder behind a link, by its resolved name")
      end
    end)
    vim.cmd.cd(vim.fn.fnameescape(before))
    cleanup()
    H.ok(ok, tostring(err))
    if ok and not linked then
      print("n/a  this system lets the account make no link to a folder: " .. tostring(why))
    end
  end)
end
