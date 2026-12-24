-- TESTS/translate_http_curl_spec.lua -- what google and deepl put on curl's command line, through the real
-- language.translate.providers.http and the real lib.nvim.net.curl. `vim.system` is a fake: it records argv, stdin
-- and the body file and answers like curl, so no process starts and nothing reaches the network. The key is made up.

return function(H)
  local touched = {
    "language.translate.providers.http",
    "language.translate.providers.google",
    "language.translate.providers.deepl",
  }
  local saved = {}
  for _, name in ipairs(touched) do
    saved[name] = package.loaded[name]
    package.loaded[name] = nil
  end

  local KEY = "not-a-real-key-123:fx"
  local TEXT = "geheimer Satz \u{00FC} & more"

  local system = vim.system
  local calls, kills = {}, {}
  local answer ---@type table|nil  nil: the process stays running until the test ends it

  ---@diagnostic disable-next-line: duplicate-set-field
  vim.system = function(argv, opts, on_exit)
    local call = { argv = argv, stdin = opts.stdin, on_exit = on_exit, timeout = opts.timeout }
    for i, a in ipairs(argv) do
      if a == "--data-binary" and argv[i + 1]:sub(1, 1) == "@" and argv[i + 1] ~= "@-" then
        call.path = argv[i + 1]:sub(2)
        call.file = table.concat(vim.fn.readfile(call.path, "b"), "\n")
      end
    end
    calls[#calls + 1] = call
    if answer then
      on_exit(answer)
    end
    return {
      kill = function(_, signal)
        kills[#kills + 1] = signal
      end,
    }
  end

  local function response(body, status)
    return {
      code = 0,
      signal = 0,
      stdout = ("HTTP/1.1 %d X\r\ncontent-type: application/json\r\n\r\n%s"):format(
        status or 200,
        body
      ),
      stderr = "",
    }
  end

  ---@return { n: integer, ok?: boolean, result?: any, handle?: table }
  local function ask(provider, cfg)
    local got = { n = 0 }
    got.handle = require("language.translate.providers." .. provider).translate(
      { TEXT },
      "EN",
      nil,
      cfg,
      function(ok, result)
        got.n, got.ok, got.result = got.n + 1, ok, result
      end
    )
    return got
  end

  local function settle(got)
    vim.wait(500, function()
      return got.n > 0
    end, 5)
  end

  ---@param call table
  local function argv_is_clean(call, label)
    local line = table.concat(call.argv, "\n")
    for _, secret in ipairs({ KEY, "not-a-real-key", "geheim", "Authorization" }) do
      H.excludes(line, secret, label .. ": not in argv: " .. secret)
    end
  end

  local ok, err = pcall(function()
    -- google: the body on stdin, nothing on disk
    answer = response('[[["secret sentence","x"]]]')
    local g = ask("google", { timeout_ms = 4000 })
    settle(g)
    H.eq(g.ok, true, "google: " .. tostring(g.result))
    H.eq(g.result[1], "secret sentence", "google: the translation")
    H.eq(#calls, 1, "google: one process, the capability probe starts none")
    argv_is_clean(calls[1], "google")
    H.eq(calls[1].stdin, "q=geheimer%20Satz%20%C3%BC%20%26%20more", "google: form body on stdin")
    H.eq(calls[1].path, nil, "google: no body file")
    H.ok(vim.tbl_contains(calls[1].argv, "--compressed"), "google: compressed")
    H.ok(vim.tbl_contains(calls[1].argv, "POST"), "google: POST")

    -- deepl: the key in the stdin config, the body in a file that is gone afterwards
    calls = {}
    answer = response('{"translations":[{"text":"secret sentence"}]}')
    local d = ask("deepl", { deepl = { api_key = KEY } })
    settle(d)
    H.eq(d.ok, true, "deepl: " .. tostring(d.result))
    H.eq(#calls, 1, "deepl: one process")
    argv_is_clean(calls[1], "deepl")
    H.contains(
      calls[1].stdin,
      'header = "Authorization: DeepL-Auth-Key ' .. KEY .. '"',
      "deepl: the key is in the curl config on stdin"
    )
    H.ok(vim.tbl_contains(calls[1].argv, "-K"), "deepl: curl reads that config")
    H.eq(vim.json.decode(calls[1].file).text[1], TEXT, "deepl: the body file has the text")
    H.eq(vim.uv.fs_stat(calls[1].path), nil, "deepl: the body file is removed")

    -- HTTP status and curl failure
    answer = response("Too Many", 429)
    local limited = ask("google", {})
    settle(limited)
    H.contains(limited.result, "HTTP 429", "google: the status is read from the headers")
    calls = {}
    answer = { code = 6, signal = 0, stdout = "", stderr = "curl: (6) no host " .. KEY }
    local down = ask("deepl", { deepl = { api_key = KEY } })
    settle(down)
    H.eq(down.ok, false, "a curl failure is a failure")
    H.contains(down.result, "curl: (6)", "with curl's message")
    H.excludes(down.result, KEY, "and without the key")
    H.eq(vim.uv.fs_stat(calls[1].path), nil, "the body file is removed after a failure too")

    -- time limit: reported as "timeout", the process is terminated, the file goes with its exit
    calls, kills, answer = {}, {}, nil
    local slow = ask("deepl", { deepl = { api_key = KEY }, timeout_ms = 20 })
    settle(slow)
    H.eq(slow.result, "timeout", "the time limit is reported as before")
    H.eq(kills[1], "sigterm", "and the process is terminated")
    calls[1].on_exit({ code = 1, signal = 15, stdout = "", stderr = "" })
    vim.wait(100)
    H.eq(slow.n, 1, "answered once")
    H.eq(vim.uv.fs_stat(calls[1].path), nil, "the body file is removed after a timeout")

    -- cancel: the callback never fires
    calls, kills = {}, {}
    local dropped = ask("deepl", { deepl = { api_key = KEY } })
    dropped.handle.cancel()
    calls[1].on_exit({ code = 1, signal = 15, stdout = "", stderr = "" })
    vim.wait(100)
    H.eq(kills[1], "sigterm", "cancel terminates the process")
    H.eq(dropped.n, 0, "and drops the callback")
    H.eq(vim.uv.fs_stat(calls[1].path), nil, "the body file is removed after a cancel")

    -- cancel after curl ended, before the callback ran
    answer = response('[[["x","y"]]]')
    local late = ask("google", {})
    -- queued behind lib.nvim's own scheduled callback: runs once the answer is in, before the caller hears it
    vim.schedule(function()
      late.handle.cancel()
    end)
    vim.wait(100)
    H.eq(late.n, 0, "a late cancel drops the callback too")

    -- a lib.nvim without body_stdin would put the body into argv (`-d`): no request is made
    local real_curl = package.loaded["lib.nvim.net.curl"]
    local sent = {}
    package.loaded["lib.nvim.net.curl"] = {
      fetch_raw = function(url, opts)
        sent[#sent + 1] = { url = url, body = opts.body }
      end,
    }
    local old = ask("google", {})
    settle(old)
    local old_deepl = ask("deepl", { deepl = { api_key = KEY } })
    settle(old_deepl)
    package.loaded["lib.nvim.net.curl"] = real_curl
    H.eq(old.ok, false, "old lib.nvim: a failure")
    H.contains(old.result, "lib.nvim", "that says what to update")
    H.contains(old_deepl.result, "lib.nvim", "for deepl too")
    H.eq(#sent, 1, "only the probe reached it, once")
    H.eq(sent[1].url, "", "without a destination")
    H.eq(sent[1].body, "probe", "and without the text")
  end)

  vim.system = system

  -- The same two request shapes through a REAL curl against a loopback server inside this Neovim: curl accepts the
  -- command line, and the header and body arrive. No external network.
  local real_ok, real_err = pcall(function()
    if vim.fn.executable("curl") ~= 1 then
      print("n/a  translate_http_curl_spec: the real-curl half needs curl")
      return
    end
    local seen = {} ---@type string[]
    local server = vim.uv.new_tcp()
    server:bind("127.0.0.1", 0)
    server:listen(8, function()
      local client = vim.uv.new_tcp()
      server:accept(client)
      local buf = ""
      client:read_start(function(read_err, chunk)
        if read_err or not chunk then
          return
        end
        buf = buf .. chunk
        local head_end = buf:find("\r\n\r\n", 1, true)
        local len = tonumber(buf:match("[Cc]ontent%-[Ll]ength:%s*(%d+)")) or 0
        if not head_end or #buf < head_end + 3 + len then
          return
        end
        seen[#seen + 1] = buf
        client:read_stop()
        client:write(
          "HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Length: 2\r\n\r\nok",
          function()
            client:close()
          end
        )
      end)
    end)
    local url = ("http://127.0.0.1:%d/"):format(server:getsockname().port)
    local http = require("language.translate.providers.http")
    local function post(request)
      local got
      request.timeout_ms = 8000
      request.raw_args = { "--noproxy", "*" }
      http.post(url, request, function(done_ok, resp)
        got = { ok = done_ok, resp = resp }
      end)
      vim.wait(10000, function()
        return got ~= nil
      end, 5)
      H.ok(got and got.ok, "real curl: " .. vim.inspect(got and got.resp))
      H.eq(got.resp.body, "ok", "real curl: the answer")
      return seen[#seen]
    end

    local plain = post({ body_stdin = "q=a%20b" })
    H.contains(plain, "\r\n\r\nq=a%20b", "stdin body arrives")
    H.contains(plain, "application/x-www-form-urlencoded", "as a form body")
    local keyed = post({
      headers = { ["Content-Type"] = "application/json" },
      secret_headers = { Authorization = "DeepL-Auth-Key " .. KEY },
      body_tmpfile = '{"text":["a\\nb"]}',
    })
    H.contains(keyed, "Authorization: DeepL-Auth-Key " .. KEY, "the secret header arrives")
    H.contains(keyed, '\r\n\r\n{"text":["a\\nb"]}', "the body file arrives byte for byte")
    H.contains(keyed, "Content-Type: application/json", "with its type")
    server:close()
  end)

  for _, name in ipairs(touched) do
    package.loaded[name] = saved[name]
  end
  H.ok(ok, tostring(err))
  H.ok(real_ok, tostring(real_err))
end
