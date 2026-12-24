---@module 'language.translate.providers.http'
---@brief The one way the HTTP engines (google, deepl) send a request: lib.nvim.net.curl.
---@description
--- A thin layer over `lib.nvim.net.curl.fetch_raw` that keeps what the engines had from `language.util.job`: a
--- cancellable handle whose callback never fires after `cancel()`, a time limit reported as "timeout" (SIGTERM, then
--- SIGKILL), and a spawn failure delivered through the callback instead of raised.
---
--- SEC-10: nothing secret or private is ever an argv element (the process list is readable by any co-resident
--- process). A body goes to curl on stdin (`body_stdin`); a request that also carries a credential needs stdin for
--- curl's `-K -` config, so its body goes through a file (`body_tmpfile`): in Neovim's own temporary directory,
--- readable by the owner only, removed as soon as curl has ended.

local job = require("language.util.job")

local M = {}

local OUTDATED =
  "this engine needs a newer lib.nvim (lib.nvim.net.curl: body_stdin/body_file); please update it"

-- lib.nvim.net.curl module -> does it know `body_stdin`
local capable = setmetatable({}, { __mode = "k" })

---@internal
--- A lib.nvim from before `body_stdin` ignores the option and puts the body into argv (`-d`), so it must be told
--- apart BEFORE the first real request. The documented contract does that without any request: `body_stdin` together
--- with a credential raises, synchronously and before anything is spawned. A lib.nvim that does not raise starts one
--- curl with an empty URL (it fails at once, no network) and the literal body "probe".
---@return table|nil curl
local function lib_curl()
  local ok, curl = pcall(require, "lib.nvim.net.curl")
  if not ok or type(curl) ~= "table" or type(curl.fetch_raw) ~= "function" then
    return nil
  end
  if capable[curl] == nil then
    local ran, err = pcall(
      curl.fetch_raw,
      "",
      { body = "probe", body_stdin = true, bearer_token = "probe" },
      function() end
    )
    capable[curl] = not ran and tostring(err):find("body_stdin", 1, true) ~= nil
  end
  return capable[curl] and curl or nil
end

---@internal
---Write `text` to a new file only the owner can read.
---@param text string
---@return string|nil path
local function write_body(text)
  local path = vim.fn.tempname()
  local fd = vim.uv.fs_open(path, "wx", 384) -- 0600
  if not fd then
    return nil
  end
  local written = vim.uv.fs_write(fd, text, 0)
  vim.uv.fs_close(fd)
  if written ~= #text then
    vim.uv.fs_unlink(path)
    return nil
  end
  return path
end

---@class Language.HttpRequest
---@field headers? table<string, string>         -- argv: never a credential
---@field secret_headers? table<string, string>  -- curl config on stdin
---@field body_stdin? string                     -- request body on stdin; not with `secret_headers`
---@field body_tmpfile? string                   -- request body through a temporary file
---@field raw_args? string[]
---@field timeout_ms? integer

---POST `url` and deliver the response (any HTTP status) or a transport error to `on_done` exactly once.
---@param url string
---@param request Language.HttpRequest
---@param on_done fun(ok: boolean, response_or_err: table|string)  -- response: lib.nvim.net.curl raw response
---@return Language.Job
function M.post(url, request, on_done)
  local finished, cancelled = false, false
  local timer, proc, exited, body_path

  local function stop_timer()
    if timer then
      pcall(function()
        timer:stop()
        timer:close()
      end)
      timer = nil
    end
  end

  local function remove_body()
    if body_path then
      vim.uv.fs_unlink(body_path)
      body_path = nil
    end
  end

  ---@param ok boolean
  ---@param result table|string
  local function finish(ok, result)
    if finished then
      return
    end
    finished = true
    stop_timer()
    vim.schedule(function()
      if not cancelled then
        on_done(ok, result)
      end
    end)
  end

  local function terminate()
    if not proc then
      return
    end
    pcall(function()
      proc:kill("sigterm")
    end)
    vim.defer_fn(function()
      if not exited then
        pcall(function()
          proc:kill("sigkill")
        end)
      end
    end, job.KILL_AFTER_MS)
  end

  ---@type Language.Job
  local handle = {
    cancel = function()
      cancelled = true
      if not finished then
        finished = true
        stop_timer()
        terminate()
      end
    end,
  }

  local curl = lib_curl()
  if not curl then
    finish(false, OUTDATED)
    return handle
  end

  local opts = {
    method = "POST",
    headers = request.headers,
    secret_headers = request.secret_headers,
    raw_args = request.raw_args,
  }
  if request.body_tmpfile then
    body_path = write_body(request.body_tmpfile)
    if not body_path then
      finish(false, "could not write the request body to a temporary file")
      return handle
    end
    opts.body_file = body_path
  else
    opts.body, opts.body_stdin = request.body_stdin, true
  end

  local spawned, result = pcall(curl.fetch_raw, url, opts, function(ok, response_or_err)
    exited = true
    remove_body()
    finish(ok, response_or_err)
  end)
  if not spawned then
    remove_body()
    finish(false, "spawn failed: " .. tostring(result):gsub("^.-:%d+:%s*", ""))
    return handle
  end
  proc = result

  local timeout_ms = request.timeout_ms
  if timeout_ms and timeout_ms > 0 and not finished then
    -- No timer means no timeout guard; the request still runs and still reports.
    timer = vim.uv.new_timer()
    if timer then
      timer:start(timeout_ms, 0, function()
        vim.schedule(function()
          if not finished then
            terminate()
            finish(false, "timeout")
          end
        end)
      end)
    end
  end

  return handle
end

return M
