---@module 'language.translate.providers.http'
---@brief The one way the HTTP engines (google, deepl) send a request: lib.nvim.net.curl.
---@description
--- A thin layer over `lib.nvim.net.curl.fetch_raw` that keeps what the engines had from `language.util.job`: a
--- cancellable handle whose callback never fires after `cancel()`, a time limit reported as "timeout" (SIGTERM, then
--- SIGKILL), and a spawn failure delivered through the callback instead of raised.
---
--- SEC-10: nothing secret or private is an argv element (the process list is readable by any co-resident process)
--- or in a file. The body goes to curl on stdin, as a line of curl's config when a credential needs stdin too. A
--- failure is named by curl's own error line only (`error_line` in lib.nvim.net.curl): the rest of its stderr can hold
--- the request.

local job = require("language.util.job")

local M = {}

local OUTDATED = "this engine needs a newer lib.nvim (lib.nvim.net.curl); please update it"

---@internal
--- An older lib.nvim puts the body into argv, refuses it beside a credential, or shows all of curl's stderr. The
--- one that does none of it has `error_line`.
---@return table|nil curl
local function lib_curl()
  local ok, curl = pcall(require, "lib.nvim.net.curl")
  if ok and type(curl) == "table" and type(curl.error_line) == "function" then
    return curl
  end
  return nil
end

---@class Language.HttpRequest
---@field headers? table<string, string>         -- argv: never a credential
---@field secret_headers? table<string, string>  -- curl config on stdin
---@field body string                             -- on stdin
---@field raw_args? string[]
---@field timeout_ms? integer

---POST `url` and deliver the response (any HTTP status) or a transport error to `on_done` exactly once.
---@param url string
---@param request Language.HttpRequest
---@param on_done fun(ok: boolean, response_or_err: table|string)  -- response: lib.nvim.net.curl raw response
---@return Language.Job
function M.post(url, request, on_done)
  local finished, cancelled = false, false
  local timer, proc, exited

  local function stop_timer()
    if timer then
      pcall(function()
        timer:stop()
        timer:close()
      end)
      timer = nil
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

  local spawned, result = pcall(curl.fetch_raw, url, {
    method = "POST",
    headers = request.headers,
    secret_headers = request.secret_headers,
    raw_args = request.raw_args,
    body = request.body,
    body_stdin = true,
  }, function(ok, response_or_err)
    exited = true
    finish(ok, response_or_err)
  end)
  if not spawned then
    -- refused by lib.nvim (a body curl's config cannot carry), or curl could not be started
    local err = tostring(result)
    local refused = err:match("^lib%.nvim%.net%.curl: (refused, [^;]*)")
    finish(false, refused or ("spawn failed: " .. err:gsub("^.-:%d+:%s*", "")))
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
