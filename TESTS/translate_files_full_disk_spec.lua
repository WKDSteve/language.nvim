-- TESTS/translate_files_full_disk_spec.lua — `replace` on a disk without room: the original stays whole. The disk is
-- a stand-in: every write of file content fails, after the file was opened.

return function(H)
  H.tracked(function()
    local config = require("language.config")
    config.setup({ translate = { history = { enable = false } } })
    local dir, cleanup = H.fixture("translate-files-full")
    local path = dir .. "/a.md"
    vim.fn.writefile({ "the original", "text" }, path, "b")
    local provider = {
      translate = function(_, _, _, _, cb)
        cb(true, { "the translation", "of it" })
      end,
    }
    local function replace()
      local done = false
      require("language.translate.files").process(
        provider,
        { { rel = "a.md", abs = path } },
        "EN",
        "replace",
        function()
          done = true
        end
      )
      vim.wait(1000, function()
        return done
      end)
    end
    local open, fs_write, fs_rename = io.open, vim.uv.fs_write, vim.uv.fs_rename
    local function restore()
      io.open, vim.uv.fs_write, vim.uv.fs_rename = open, fs_write, fs_rename -- luacheck: ignore 122
    end
    local ok, err = pcall(function()
      ---@diagnostic disable-next-line: duplicate-set-field
      io.open = function(name, mode) -- luacheck: ignore 122
        local fd, why = open(name, mode)
        if not fd or not (mode or "r"):find("w") then
          return fd, why
        end
        return {
          write = function()
            return nil, "No space left on device"
          end,
          close = function()
            return fd:close()
          end,
        }
      end
      ---@diagnostic disable-next-line: duplicate-set-field
      vim.uv.fs_write = function()
        return nil, "ENOSPC: no space left on device"
      end
      replace()
      restore()
      H.eq(H.read(path), "the original\ntext", "the original is untouched")
      H.eq(#vim.fn.readdir(dir), 1, "and nothing is left beside it")

      -- Windows: the rename onto a file that a program has open is refused.
      ---@diagnostic disable-next-line: duplicate-set-field
      vim.uv.fs_rename = function()
        return nil, "EPERM: operation not permitted"
      end
      replace()
      restore()
      H.eq(H.read(path), "the translation\nof it", "then the file is written directly")
      H.eq(#vim.fn.readdir(dir), 1, "without a leftover")
    end)
    restore()
    cleanup()
    config.setup({})
    H.ok(ok, tostring(err))
  end)
end
