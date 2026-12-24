-- TESTS/spell_buffer_of_path_spec.lua — which buffer an issue of a cwd/path scan belongs to: the one of exactly that
-- file, never one whose name merely contains the path (a.md and a.md.bak).

return function(H)
  H.tracked(function()
    local dir, cleanup = H.fixture("buffer-of-path")
    vim.fn.writefile({ "zzqxa" }, dir .. "/a.md")
    vim.fn.writefile({ "zzqxbak" }, dir .. "/a.md.bak")
    local bak = vim.fn.bufadd(dir .. "/a.md.bak")
    vim.fn.bufload(bak)
    local util = require("language.spell.providers.util")
    local ok, err = pcall(function()
      H.eq(util.bufnr_for(dir .. "/a.md"), nil, "a.md is not open")
      H.eq(util.bufnr_for(dir .. "/a.md.bak"), bak, "a.md.bak is")

      local found
      require("language.spell.providers.native").scan_tree(
        { kind = "path", path = dir },
        {},
        function(issues)
          found = issues
        end
      )
      vim.wait(1000, function()
        return found ~= nil
      end)
      H.eq(#found, 1, "one file is scanned")
      H.eq(found[1].word, "zzqxa", "its own text, not the one of the backup")
      H.eq(found[1].bufnr, nil, "and the issue names no buffer")

      local a = vim.fn.bufadd(dir .. "/a.md")
      H.eq(util.bufnr_for(dir .. "/a.md"), a, "once it is open, it is found")
    end)
    cleanup()
    H.ok(ok, tostring(err))
  end)
end
