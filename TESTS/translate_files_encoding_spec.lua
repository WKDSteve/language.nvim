-- TESTS/translate_files_encoding_spec.lua — a file that is not UTF-8 text is not sent and overwritten as if it were:
-- UTF-16 is left out in every mode, another encoding (cp1252) where the original would be replaced.

return function(H)
  local dir, cleanup = H.fixture("translate-files-encoding")
  local files = require("language.translate.files")
  require("language.config").setup({ translate = { history = { enable = false } } })

  local said = {}
  local notify = vim.notify
  vim.notify = function(msg)
    said[#said + 1] = tostring(msg)
  end

  local function put(name, data)
    local path = dir .. "/" .. name
    local fd = assert(io.open(path, "wb"))
    fd:write(data)
    fd:close()
    return path
  end
  local function bytes(path)
    local fd = assert(io.open(path, "rb"))
    local data = fd:read("*a")
    fd:close()
    return data
  end

  local sent = 0
  local provider = {
    translate = function(lines, _, _, _, cb)
      sent = sent + 1
      cb(
        true,
        vim.tbl_map(function()
          return "translated"
        end, lines)
      )
    end,
  }
  local function run(path, mode)
    local done = false
    files.process(provider, { { rel = vim.fs.basename(path), abs = path } }, "EN", mode, function()
      done = true
    end)
    H.ok(
      vim.wait(2000, function()
        return done
      end),
      "finished"
    )
  end

  local ok, err = pcall(function()
    local utf16 = "\255\254H\0a\0l\0l\0o\0\r\0\n\0"
    local path = put("wide.txt", utf16)
    for _, mode in ipairs({ "replace", "suffix" }) do
      run(path, mode)
    end
    H.eq(sent, 0, "UTF-16 is not sent")
    H.eq(bytes(path), utf16, "and not overwritten")
    H.eq(vim.uv.fs_stat(dir .. "/wide.EN.txt"), nil, "no copy of it either")
    H.contains(table.concat(said, "\n"), "not UTF-8", "and it is said")

    local latin = "Gr\252\223e\r\n"
    local old = put("old.txt", latin)
    run(old, "replace")
    H.eq(sent, 0, "a cp1252 file is not sent for a replacement")
    H.eq(bytes(old), latin, "and not overwritten")
    run(old, "suffix")
    H.eq(sent, 1, "a copy next to it is allowed: the original stays")

    run(put("plain.txt", "Gr\195\188\195\159e \240\159\152\128\n"), "replace")
    H.eq(sent, 2, "UTF-8 is replaced")
    H.eq(bytes(dir .. "/plain.txt"), "translated\n", "with the translation")
  end)

  vim.notify = notify
  cleanup()
  H.ok(ok, tostring(err))
end
