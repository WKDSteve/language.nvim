---@module 'language.translate.curl_error'
---@brief What of a failed curl request may be shown.
---@description
--- curl writes the request to stderr, header with the key and body included, when the user's curlrc says `verbose`
--- or `trace-ascii`. Only curl's own error line (`curl: (56) ...`) and the messages of `language.util.job` are
--- passed on, so neither the key nor the text ends up in a notification or in `:messages` (SEC-10).

---@param err string  -- the `err` of `language.util.job`
---@return string|nil message  -- nil: nothing in it that may be shown
return function(err)
  if
    err == "timeout"
    or err:find("^spawn failed: ")
    or err:find("^killed by signal %d+$")
    or err:find("^refus")
  then
    return err
  end
  return ("\n" .. err):match("\n(curl: [^\r\n]*)")
end
