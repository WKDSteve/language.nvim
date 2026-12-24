-- TESTS/translate_office_full_disk_spec.lua — a part of an Office file that could not be written completely: the run
-- fails, no copy is packed. The archive tools and the disk are stand-ins.

return function(H)
  local zip = require("language.translate.office.zip")
  local inspect_file, unpack, pack, open = zip.inspect_file, zip.unpack, zip.pack, io.open
  local packed, got = false, nil
  local part = "word/document.xml"
  zip.inspect_file = function()
    return { { name = part, size = 10, dir = false } }
  end
  ---@diagnostic disable-next-line: duplicate-set-field
  zip.unpack = function(_, dir, _, cb)
    vim.fn.mkdir(dir .. "/word", "p")
    local fd = assert(open(dir .. "/" .. part, "wb"))
    fd:write("<w:p><w:r><w:t>hallo</w:t></w:r></w:p>")
    fd:close()
    cb(true)
  end
  ---@diagnostic disable-next-line: duplicate-set-field
  zip.pack = function(_, _, _, cb)
    packed = true
    cb(true)
  end
  ---@diagnostic disable-next-line: duplicate-set-field
  io.open = function(name, mode) -- luacheck: ignore 122
    if mode ~= "wb" then
      return open(name, mode)
    end
    return {
      write = function(self)
        return self
      end,
      close = function()
        return nil, "No space left on device"
      end,
    }
  end
  local ok, err = pcall(function()
    require("language.translate.office").translate_file("report.docx", "EN", {
      cfg = {},
      provider = {
        translate = function(_, _, _, _, cb)
          cb(true, { "hello" })
        end,
      },
    }, function(done, res)
      got = { done, res }
    end)
    vim.wait(1000, function()
      return got ~= nil
    end)
  end)
  zip.inspect_file, zip.unpack, zip.pack, io.open = inspect_file, unpack, pack, open -- luacheck: ignore 122
  H.ok(ok, tostring(err))
  H.eq(got and got[1], false, "the run fails")
  H.contains(got[2], "cannot write", "with the reason")
  H.eq(packed, false, "nothing is packed")
end
