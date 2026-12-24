---@module 'language.translate.providers.deepl'
---@brief DeepL translation provider (official REST API).
---@description
--- Uses the official DeepL API. The auth key is read from `translate.deepl.
--- api_key` or the `DEEPL_API_KEY` environment variable (never a global). Free
--- keys (suffix ":fx") hit api-free.deepl.com, paid keys hit api.deepl.com.
--- The request goes through lib.nvim.net.curl (language.translate.providers.http):
--- the auth header is handed to curl on stdin (a `-K -` config) and the JSON body,
--- built with vim.json, through a private temporary file (curl cannot read both
--- from stdin), so neither the key nor the text is ever an argv element.

require("language.translate.@types")

local http = require("language.translate.providers.http")

local M = {}

M.name = "deepl"

---@internal
---DeepL accepts at most 50 texts per request and a request body of 128 KiB;
---the cost leaves room for the JSON quoting/escaping of each text.
---@type LanguageTranslateLimits
M.limits = {
  max_bytes = 60000,
  max_lines = 50,
  cost = function(line)
    return #line + 8
  end,
}

---@internal
---Resolve the API key from config or environment.
---@param cfg LanguageTranslateCfg
---@return string|nil
local function api_key(cfg)
  local key = cfg.deepl and cfg.deepl.api_key
  if type(key) == "string" and key ~= "" then
    return key
  end
  local env = vim.env.DEEPL_API_KEY
  if type(env) == "string" and env ~= "" then
    return env
  end
  return nil
end

---Available when curl exists and a key is configured.
---@see LanguageTranslateProvider
---@param cfg LanguageTranslateCfg
---@return boolean
function M.available(cfg)
  return M.unavailable(cfg) == nil
end

---Why the engine is not available, or nil when it is.
---@see LanguageTranslateProvider
---@param cfg LanguageTranslateCfg
---@return string|nil
function M.unavailable(cfg)
  if vim.fn.executable("curl") ~= 1 then
    return "curl not found"
  end
  if api_key(cfg) == nil then
    return "no DeepL API key (set translate.deepl.api_key or $DEEPL_API_KEY)"
  end
  return nil
end

---@internal
---@param key string
---@return string
local function host(key)
  return key:sub(-3) == ":fx" and "https://api-free.deepl.com/v2/translate"
    or "https://api.deepl.com/v2/translate"
end

---@internal
---No error text may carry the key, whatever curl or the service put into it.
---@param msg any
---@param key string
---@return string
local function redact(msg, key)
  return (tostring(msg):gsub(vim.pesc(key), "<key>"))
end

---Translate lines. DeepL returns one translation per input element, so the
---result stays aligned with the input lines.
---@param lines string[]
---@param target string
---@param source string|nil
---@param cfg LanguageTranslateCfg
---@param cb fun(ok: boolean, result: string[]|string)
---@return Language.Job|nil
function M.translate(lines, target, source, cfg, cb)
  local key = api_key(cfg)
  if not key then
    cb(false, "no DeepL API key (set translate.deepl.api_key or $DEEPL_API_KEY)")
    return nil
  end
  local body = vim.json.encode({
    text = lines,
    target_lang = target,
    source_lang = (source and source ~= "") and source or nil,
  })

  return http.post(host(key), {
    headers = { ["Content-Type"] = "application/json" },
    secret_headers = { Authorization = "DeepL-Auth-Key " .. key },
    body_tmpfile = body,
    timeout_ms = cfg.timeout_ms or 8000,
  }, function(ok, resp)
    if not ok then
      cb(false, redact(resp, key))
      return
    end
    local decoded_ok, decoded = pcall(vim.json.decode, resp.body)
    if not decoded_ok or type(decoded) ~= "table" then
      cb(false, "invalid DeepL response")
      return
    end
    if decoded.message then
      cb(false, "DeepL: " .. redact(decoded.message, key))
      return
    end
    local translations = decoded.translations
    -- One translation per text that was sent; fewer would drop the lines they stand for.
    if type(translations) ~= "table" or #translations ~= #lines then
      cb(false, "unexpected DeepL response shape")
      return
    end
    local result = {}
    for i = 1, #translations do
      local text = type(translations[i]) == "table" and translations[i].text
      if type(text) ~= "string" then
        cb(false, "unexpected DeepL response shape")
        return
      end
      result[i] = text
    end
    cb(true, result)
  end)
end

return M
