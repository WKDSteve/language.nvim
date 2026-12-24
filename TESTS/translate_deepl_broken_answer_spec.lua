-- TESTS/translate_deepl_broken_answer_spec.lua — a DeepL answer with `null` for a translation, or with fewer
-- translations than texts, is reported through the callback (once), it neither raises nor drops lines.

return function(H)
  local deepl = require("language.translate.providers.deepl")
  local system = vim.system
  local body
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.system = function(_, _, on_exit)
    on_exit({ code = 0, signal = 0, stdout = "HTTP/1.1 200 OK\r\n\r\n" .. body, stderr = "" })
    return { kill = function() end }
  end
  local function ask()
    local got = {}
    deepl.translate(
      { "eins", "zwei" },
      "EN",
      nil,
      { deepl = { api_key = "test" } },
      function(ok, result)
        got[#got + 1] = { ok = ok, result = result }
      end
    )
    -- an error in the callback of the job reaches the wait
    local ran = pcall(vim.wait, 200, function()
      return #got > 0
    end)
    return got, ran
  end
  local ok, err = pcall(function()
    for _, broken in ipairs({
      '{"translations":[null,{"text":"two"}]}',
      '{"translations":[{"text":null},{"text":"two"}]}',
      '{"translations":[{"text":"one"}]}',
    }) do
      body = broken
      local got, ran = ask()
      H.ok(ran, "no error is raised: " .. broken)
      H.eq(#got, 1, "answered once: " .. broken)
      H.eq(got[1].ok, false, "as a failure: " .. broken)
      H.contains(got[1].result, "DeepL response", "that names the engine")
    end
    body = '{"translations":[{"text":"one"},{"text":"two"}]}'
    H.eq(table.concat(ask()[1].result, "|"), "one|two", "a whole answer passes")
  end)
  vim.system = system
  H.ok(ok, tostring(err))
end
