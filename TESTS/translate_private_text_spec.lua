-- TESTS/translate_private_text_spec.lua -- what the google and deepl engines hand to curl, and what they say when it
-- fails: neither the text nor the key is in the command line, in a file or in an error message.
-- `curl` is a stand-in on $PATH that writes down what it was given; nothing leaves the machine.

return function(H)
  if vim.fn.has("win32") == 1 then
    print("n/a  translate_private_text_spec: the stand-in for curl is a shell script")
    return
  end

  local KEY = "test-key-not-a-real-one:fx"
  local TEXT = {
    "@starts with an at sign",
    'Grüße & a=b 100% c+d "quoted" back\\slash \\n',
    "",
    "\ttab, 中文, 'single' $HOME `x`",
  }

  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  local old_path, old_key = vim.env.PATH, vim.env.DEEPL_API_KEY
  vim.env.DEEPL_API_KEY = nil

  ---@param name string
  ---@return string
  local function read(name)
    local fd = io.open(dir .. "/" .. name, "rb")
    if not fd then
      return ""
    end
    local data = fd:read("*a")
    fd:close()
    return data
  end

  ---The stand-in: notes argv and stdin, then runs `tail`.
  ---@param tail string
  local function fake_curl(tail)
    local path = dir .. "/curl"
    local fd = assert(io.open(path, "wb"))
    fd:write(
      ('#!/bin/sh\nd=%s\nprintf "%%s\\n" "$@" > "$d/argv"\ncat > "$d/stdin"\n%s\n'):format(
        vim.fn.shellescape(dir),
        tail
      )
    )
    fd:close()
    assert(vim.uv.fs_chmod(path, 448)) -- 0700
  end

  ---@param engine string
  ---@param timeout_ms? integer
  ---@return boolean|nil ok, any result
  local function translate(engine, timeout_ms)
    os.remove(dir .. "/argv")
    os.remove(dir .. "/stdin")
    local ok, result
    require("language.translate.providers." .. engine).translate(
      TEXT,
      "EN",
      nil,
      { deepl = { api_key = KEY }, timeout_ms = timeout_ms or 8000 },
      function(o, r)
        ok, result = o, r
      end
    )
    vim.wait(10000, function()
      return ok ~= nil
    end, 5)
    return ok, result
  end

  ---@param where string
  ---@param what string
  local function private(where, what)
    H.excludes(where, KEY, what .. ": not the key")
    for _, line in ipairs(TEXT) do
      if line ~= "" then
        H.excludes(where, line, what .. ": not the text")
      end
    end
  end

  local passed, err = pcall(function()
    vim.env.PATH = dir .. ":" .. old_path

    for _, engine in ipairs({ "google", "deepl" }) do
      -- in flight: the text is in no file of Neovim's temporary folder either
      local there = {}
      for _, name in ipairs(vim.fn.readdir(vim.fs.dirname(dir))) do
        there[name] = true
      end
      fake_curl('ls "$(dirname "$d")" > "$d/files"\nexit 7')
      local ok, message = translate(engine)
      H.eq(ok, false, engine .. ": a failed request is reported")
      private(read("argv"), engine .. " argv")
      private(tostring(message), engine .. " plain failure")
      local listed = vim.split(vim.trim(read("files")), "\n")
      H.ok(vim.tbl_contains(listed, vim.fs.basename(dir)), engine .. ": the folder was listed")
      local new = vim.tbl_filter(function(name)
        return not there[name]
      end, listed)
      H.eq(table.concat(new, ", "), "", engine .. ": no file is written")

      -- the bytes arrive as they are
      local sent = read("stdin")
      if engine == "google" then
        H.eq(sent:sub(1, 2), "q=", "google: a form body is stdin")
        H.eq(
          require("lib.nvim.uri").decode(sent:sub(3)),
          table.concat(TEXT, "\n"),
          "google: byte for byte"
        )
      else
        local header, body = sent:match('^header = "(.-)"\ndata%-raw = "(.*)"\n$')
        H.eq(header, "Authorization: DeepL-Auth-Key " .. KEY, "deepl: the key is stdin")
        local unescape = { ["\\"] = "\\", ['"'] = '"', n = "\n", r = "\r", t = "\t", v = "\v" }
        local json = (body or ""):gsub("\\(.)", unescape)
        H.eq(
          table.concat(vim.json.decode(json).text, "\n"),
          table.concat(TEXT, "\n"),
          "deepl: the text is stdin, byte for byte"
        )
      end

      -- `verbose` or `trace-ascii` in the user's ~/.curlrc: curl writes the request to stderr
      fake_curl(
        'cat "$d/stdin" >&2\nprintf "\\ncurl: (56) Recv failure: reset by peer\\n" >&2\nexit 56'
      )
      ok, message = translate(engine)
      H.eq(ok, false, engine .. ": the talkative failure is reported")
      private(tostring(message), engine .. " talkative failure")
      H.contains(tostring(message), "Recv failure: reset by peer", engine .. ": with curl's reason")

      fake_curl('cat "$d/stdin" >&2\nkill -9 $$')
      ok, message = translate(engine)
      H.eq(ok, false, engine .. ": a killed curl is reported")
      private(tostring(message), engine .. " killed")

      fake_curl('cat "$d/stdin" >&2\nexec sleep 20')
      ok, message = translate(engine, 300)
      H.eq(ok, false, engine .. ": the time limit is reported")
      H.eq(message, "timeout", engine .. ": as a timeout")

      vim.env.PATH = dir .. "/nothing-here"
      ok, message = translate(engine)
      vim.env.PATH = dir .. ":" .. old_path
      H.eq(ok, false, engine .. ": a missing curl is reported")
      H.contains(tostring(message), "spawn failed", engine .. ": as such")
      private(tostring(message), engine .. " missing curl")
    end

    -- an answer that repeats the key
    fake_curl(
      ([[printf 'HTTP/1.1 403 Forbidden\r\n\r\n{"message":"key %s is not valid"}']]):format(KEY)
    )
    local ok, message = translate("deepl")
    H.eq(ok, false, "deepl: the refusal is reported")
    H.eq(message, "DeepL: key <key> is not valid", "deepl: without the key")
  end)

  vim.env.PATH = old_path
  vim.env.DEEPL_API_KEY = old_key
  vim.fn.delete(dir, "rf")
  if not passed then
    error(err, 0)
  end
end
