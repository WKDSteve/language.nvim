-- TESTS/thesaurus_private_word_spec.lua -- the looked-up word reaches curl, but not through its command line, and a
-- failed lookup does not name it. `vim.system` is a fake: no process starts, nothing reaches the network.

return function(H)
  local names = { "language.thesaurus", "lib.nvim.net.curl" }
  local saved = {}
  for _, name in ipairs(names) do
    saved[name] = package.loaded[name]
    package.loaded[name] = nil
  end
  local system, notify, executable = vim.system, vim.notify, vim.fn.executable
  local calls, messages, answer = {}, {}, nil

  local passed, err = pcall(function()
    require("language.config").setup({ thesaurus = { enable = true, source = "datamuse" } })
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.fn.executable = function()
      return 1
    end
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.notify = function(message)
      messages[#messages + 1] = tostring(message)
    end
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.system = function(argv, opts, on_exit)
      calls[#calls + 1] = { argv = table.concat(argv, "\n"), stdin = opts.stdin or "" }
      on_exit(answer)
      return { kill = function() end }
    end

    ---@return string[]|nil
    local function lookup()
      local got
      require("language.thesaurus").synonyms("grün&word", function(found)
        got = found
      end)
      vim.wait(1000, function()
        return got ~= nil
      end, 5)
      return got
    end

    answer = {
      code = 0,
      signal = 0,
      stdout = 'HTTP/1.1 200 OK\r\n\r\n[{"word":"green"}]',
      stderr = "",
    }
    H.eq((lookup() or {})[1], "green", "the synonym comes back")
    H.eq(#calls, 1, "one process")
    H.excludes(calls[1].argv, "gr%C3%BCn", "the word is not in argv")
    H.contains(calls[1].stdin, 'url = "https://api.datamuse.com/words?', "the URL is on stdin")
    H.contains(calls[1].stdin, "rel_syn=gr%C3%BCn%26word", "with the word")

    answer = {
      code = 6,
      signal = 0,
      stdout = "",
      stderr = "> GET /words?rel_syn=gr%C3%BCn%26word\ncurl: (6) Could not resolve host\n",
    }
    H.eq(#(lookup() or { "none" }), 0, "a failed lookup has no synonyms")
    vim.wait(1000, function()
      return #messages > 0
    end, 5)
    local message = table.concat(messages, "\n")
    H.contains(message, "curl: (6) Could not resolve host", "it is reported with curl's reason")
    H.excludes(message, "gr%C3%BCn", "without the word")
  end)

  vim.system, vim.notify, vim.fn.executable = system, notify, executable
  for _, name in ipairs(names) do
    package.loaded[name] = saved[name]
  end
  require("language.config").setup({})
  if not passed then
    error(err, 0)
  end
end
