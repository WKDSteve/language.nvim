-- TESTS/translate_office_unpack_name_spec.lua — the archive tools never see the name of the user's file: `unzip`
-- reads `[ ] * ?` in it as a pattern ("report[1].docx" matches "report1.docx" beside it). Packing writes under a
-- name of our own as well. The tool is a stand-in.

return function(H)
  local zip = require("language.translate.office.zip")
  local job = require("language.util.job")
  local dir, cleanup = H.fixture("office-unpack-name")
  local run = job.run

  local own, other = dir .. "/report[1].docx", dir .. "/report1.docx"
  vim.fn.writefile({ "own" }, own)
  vim.fn.writefile({ "other" }, other)

  local argv, seen, done, cancels
  ---@diagnostic disable-next-line: duplicate-set-field
  job.run = function(a, o)
    argv, done = a, o.on_done
    seen = nil
    for _, arg in ipairs(a) do
      if arg:find("%.zip$") or arg:find("%.docx$") then
        seen = { path = arg, content = H.read(arg) }
      end
    end
    return {
      cancel = function()
        cancels = cancels + 1
      end,
    }
  end

  local ok, err = pcall(function()
    for _, tool in ipairs({ "unzip", "tar", "7z" }) do
      for _, succeeds in ipairs({ true, false }) do
        local got
        cancels = 0
        zip.unpack(own, dir .. "/out", { tool = tool, inspected = true }, function(o, e)
          got = { o, e }
        end)
        H.ok(seen, tool .. ": an archive is handed over: " .. table.concat(argv, " "))
        local name = vim.fs.basename(seen.path)
        H.falsy(name:find("[%[%]%*%?]"), tool .. ": no pattern characters in " .. name)
        H.falsy(name:find("^[-@]"), tool .. ": not read as a switch or a list: " .. name)
        H.eq(seen.content, "own", tool .. ": it is the chosen file")
        done(succeeds, "", "broken")
        H.eq(got[1], succeeds, tool .. ": the answer is passed on")
        H.eq(vim.uv.fs_stat(seen.path), nil, tool .. ": the copy is removed")
      end

      cancels = 0
      local handle = zip.unpack(
        own,
        dir .. "/out",
        { tool = tool, inspected = true },
        function() end
      )
      handle.cancel()
      H.eq(cancels, 1, tool .. ": a cancel stops the tool")
      H.eq(vim.uv.fs_stat(seen.path), nil, tool .. ": a cancel removes the copy")
    end

    -- packing: the tool writes under a name of our own too, and the result ends up under the asked name
    local out = dir .. "/report[1]_de.docx"
    for _, tool in ipairs({ "zip", "tar", "7z" }) do
      local got
      zip.pack(dir, out, { tool = tool }, function(o, e)
        got = { o, e }
      end)
      local written
      for _, arg in ipairs(argv) do
        if arg:find("%.zip$") then
          written = arg
        end
      end
      H.ok(written, tool .. ": an archive name is handed over: " .. table.concat(argv, " "))
      local name = vim.fs.basename(written)
      H.falsy(name:find("[%[%]%*%?]"), tool .. ": no pattern characters in " .. name)
      vim.fn.writefile({ "packed by " .. tool }, written)
      done(true, "", "")
      H.eq(got[1], true, tool .. ": packed: " .. tostring(got[2]))
      H.contains(H.read(out), "packed by " .. tool, tool .. ": under the asked name")
      H.eq(vim.uv.fs_stat(written), nil, tool .. ": the own file is removed")
      H.eq(vim.uv.fs_stat(out .. ".part.zip"), nil, tool .. ": and no half archive is left")
    end

    argv = nil
    local got
    zip.unpack(
      dir .. "/gone.docx",
      dir .. "/out",
      { tool = "unzip", inspected = true },
      function(o, e)
        got = { o, e }
      end
    )
    H.eq(got[1], false, "a file that cannot be copied")
    H.contains(got[2], "gone.docx", "is named")
    H.eq(argv, nil, "and no tool runs")
    H.eq(H.read(other), "other", "the neighbour is untouched")
  end)

  job.run = run
  cleanup()
  if not ok then
    error(err, 0)
  end
end
