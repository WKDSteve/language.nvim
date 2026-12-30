---@module 'language.translate.providers.google'
---@brief Google Translate provider via the keyless `gtx` endpoint.
---@description
--- Uses `translate.googleapis.com/translate_a/single?client=gtx` — the
--- established keyless endpoint used by translate-shell and many CLI tools —
--- instead of the fragile private Apps-Script relay of the original
--- uga-rosa/translate.nvim. Requires only `curl`. The request goes through
--- lib.nvim.net.curl (language.translate.providers.http): an argv list, so the
--- payload is never shell-interpolated. The url-encoded text is a POST body
--- handed to curl on stdin (`--data-binary @-`), so it is neither part of the URL
--- (no URL-length limit, no percent-encoding budget) nor of the command line (no
--- Windows command-line limit).
---
--- Response shape: `[[["translated","source",...],[...]], ...]`. The first
--- element is a list of segments; segment[1] holds each translated chunk.

require("language.translate.@types")

local http = require("language.translate.providers.http")

local M = {}

M.name = "google"

---@internal
---A block is a POST body, so a line costs its raw bytes (+1 for the separator,
---the default cost). 15 000 is conservative: the endpoint answered complete
---translations for bodies of 57 000 bytes in a measurement (multi-line ASCII,
---Cyrillic, one 15 000-byte Japanese line). A line above it is cut at sentence
---or word boundaries by `translate/chunk.lua`. The endpoint is keyless and
---answers a burst of requests with HTTP 429, so the blocks of one call are
---sent with a short pause between them (`translate.block_pause_ms`).
---@type LanguageTranslateLimits
M.limits = { max_bytes = 15000, pause_ms = 300 }

local ENDPOINT = "https://translate.googleapis.com/translate_a/single"

---curl is the only requirement.
---@see LanguageTranslateProvider
---@param _cfg LanguageTranslateCfg
---@return boolean
function M.available(_cfg)
  return require("language.util.installed")("curl")
end

---@internal
---Form-encode a value, as `curl --data-urlencode` did (ASCII classes spelled out: `%w` follows the locale).
---@param s string
---@return string
local function urlencode(s)
  return (s:gsub("[^A-Za-z0-9%-%._~]", function(c)
    return ("%%%02X"):format(c:byte())
  end))
end

---@internal
---A failure the endpoint reported itself (status, HTML page), named plainly.
---@param body string
---@param status integer
---@return string|nil err
local function endpoint_error(body, status)
  if status == 429 then
    return "rate limited by the keyless endpoint (HTTP 429); wait a moment or translate less at once"
  end
  if status < 200 or status >= 300 then
    return ("the endpoint answered HTTP %d"):format(status)
  end
  if body:match("^[ \t\r\n]*<") then
    return "the endpoint answered with an HTML page instead of a translation "
      .. "(rate limit or block); wait a moment or translate less at once"
  end
  return nil
end

---@internal
---Parse the gtx JSON response into a single translated string.
---@param body string
---@return string|nil text, string|nil err
local function parse(body)
  local ok, decoded = pcall(vim.json.decode, body)
  if not ok or type(decoded) ~= "table" then
    return nil, "invalid translation response"
  end
  local segments = decoded[1]
  if type(segments) ~= "table" then
    return nil, "unexpected translation response shape"
  end
  local parts = {}
  for i = 1, #segments do
    local seg = segments[i]
    if type(seg) == "table" and type(seg[1]) == "string" then
      parts[#parts + 1] = seg[1]
    end
  end
  return table.concat(parts), nil
end

---Translate lines to `target`. Joins the block into one request (preserving
---embedded newlines) and splits the result back into lines.
---@param lines string[]
---@param target string
---@param source string|nil
---@param cfg LanguageTranslateCfg
---@param cb fun(ok: boolean, result: string[]|string)
---@return Language.Job|nil
function M.translate(lines, target, source, cfg, cb)
  local text = table.concat(lines, "\n")
  if text:match("^[ \t\r\n\f\v]*$") then
    -- Nothing to translate (the endpoint would answer with nothing, too): the
    -- lines come back as they are, so the line count survives.
    cb(true, vim.list_slice(lines))
    return nil
  end

  local url = ("%s?client=gtx&sl=%s&tl=%s&dt=t"):format(
    ENDPOINT,
    (source and source ~= "") and source or "auto",
    target
  )

  return http.post(url, {
    body = "q=" .. urlencode(text), -- newlines are kept (%0A)
    raw_args = { "--compressed" },
    timeout_ms = cfg.timeout_ms or 8000,
  }, function(ok, resp)
    if not ok then
      cb(false, resp)
      return
    end
    local body = resp.body
    local eerr = endpoint_error(body, resp.status)
    if eerr then
      cb(false, eerr)
      return
    end
    local translated, perr = parse(body)
    if not translated then
      cb(false, perr or "could not parse translation")
      return
    end
    cb(true, vim.split(translated, "\n", { plain = true }))
  end)
end

return M
