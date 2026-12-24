---@module 'language.thesaurus'
---@brief Synonym lookup + replace the word under the cursor (writing aid).
---@description
--- Looks up synonyms for a word and lets you replace the word under the cursor
--- with a chosen one. Default source is the free, keyless Datamuse API
--- (`rel_syn`), queried async via lib.nvim.net.curl; set `thesaurus.custom`
--- for a different source/language. Idea from vim-lexical.

local api = vim.api

local M = {}

---@internal
---@return LanguageThesaurusCfg
local function cfg()
  return require("language.config").get().thesaurus
end

---Parse Datamuse JSON (`[{"word":...}, ...]`) into a synonym list.
---@param body string
---@param max integer
---@return string[] synonyms
---@return string|nil err  reason the list is empty, when the body did not decode
function M.parse_datamuse(body, max)
  local ok, decoded = pcall(vim.json.decode, body)
  if not ok or type(decoded) ~= "table" then
    return {}, "invalid response from Datamuse"
  end
  local out = {}
  for i = 1, #decoded do
    local w = type(decoded[i]) == "table" and decoded[i].word
    if type(w) == "string" and w ~= "" then
      out[#out + 1] = w
      if #out >= max then
        break
      end
    end
  end
  return out, nil
end

---Fetch synonyms for `word`, delivering them via `cb`.
---@param word string
---@param cb fun(synonyms: string[])
---@return nil
function M.synonyms(word, cb)
  local c = cfg()
  if type(word) ~= "string" or word == "" then
    cb({})
    return
  end

  if c.source == "custom" and type(c.custom) == "function" then
    local ok, err = pcall(c.custom, word, function(syns)
      cb(type(syns) == "table" and syns or {})
    end)
    if not ok then
      -- A broken custom source must not read as "no synonyms for this word"
      -- -- that is the one outcome indistinguishable from a genuinely empty
      -- result (ERR-11). Mirrors the same fix already applied to
      -- spell/providers/custom.lua's cmd()/parse().
      require("lib.nvim.notify")
        .create("[language.thesaurus]")
        .error(("thesaurus.custom failed: %s"):format(tostring(err)))
      cb({})
    end
    return
  end

  -- Reported out of docs/install.json rather than as a bare "curl not
  -- found": the spec already holds the reason and a package name for nine
  -- managers, and this is the moment a user actually wants both. Notifies
  -- itself (this path has no error channel of its own -- `cb({})` returns
  -- an empty result set, not a failure), so `check`, not `lines`.
  local ok_rt, rt = pcall(require, "lib.nvim.deps.require_tool")
  if ok_rt then
    if not rt.check("language.nvim", "curl") then
      cb({})
      return
    end
  elseif vim.fn.executable("curl") ~= 1 then
    require("lib.nvim.notify").create("[language.thesaurus]").error("curl not found")
    cb({})
    return
  end

  -- Word and limit travel as url-encoded query params (`query`, which adds the
  -- `?` itself, so the base URL carries none). `url_stdin`: the word is not in
  -- curl's command line, which every process on the machine can read.
  require("lib.nvim.net.curl").fetch_raw("https://api.datamuse.com/words", {
    query = { rel_syn = word, max = tostring(c.max or 20) },
    url_stdin = true,
    timeout_ms = c.timeout_ms or 6000,
  }, function(ok, resp)
    local tnotify = require("lib.nvim.notify").create("[language.thesaurus]")
    if not ok then
      -- A curl failure (network down, DNS, timeout, ...) must not read as
      -- "no synonyms for this word" -- that is the one outcome
      -- indistinguishable from a genuinely empty Datamuse result (ERR-11).
      tnotify.warn(("thesaurus lookup failed: %s"):format(resp ~= "" and resp or "request failed"))
      cb({})
      return
    end
    local syns, perr = M.parse_datamuse(resp.body or "", c.max or 20)
    if perr then
      tnotify.warn(("thesaurus lookup: %s"):format(perr))
    end
    cb(syns)
  end)
end

---Find the word under the cursor and its byte span on the current line.
---@return string word, integer sr, integer sc, integer er, integer ec  -- 0-based, end-exclusive
function M.word_under_cursor()
  local pos = api.nvim_win_get_cursor(0)
  local row, col = pos[1] - 1, pos[2]
  local line = api.nvim_get_current_line()
  if line == "" then
    return "", row, col, row, col
  end
  -- Expand [%w_'] and the letters outside ASCII around the cursor, character by character: a byte pattern ends the
  -- word at every umlaut (`schön` was looked up, and replaced, as `sch`).
  ---@type { from: integer, to: integer, word: boolean }[]  1-based, inclusive bytes
  local chars = {}
  local at
  for from, char in line:gmatch("()([%z\1-\127\194-\244][\128-\191]*)") do
    local word
    if #char == 1 then
      word = char:match("[%w_']") ~= nil
    else
      word = vim.fn.charclass(char) == 2
    end
    chars[#chars + 1] = { from = from, to = from + #char - 1, word = word }
    if from <= col + 1 then
      at = #chars
    end
  end
  -- If the cursor sits just past the word end, step back onto it.
  if at and not chars[at].word and at > 1 and chars[at - 1].word then
    at = at - 1
  end
  if not at or not chars[at].word then
    return "", row, col, row, col
  end
  local s, e = at, at
  while s > 1 and chars[s - 1].word do
    s = s - 1
  end
  while e < #chars and chars[e + 1].word do
    e = e + 1
  end
  local from, to = chars[s].from, chars[e].to
  return line:sub(from, to), row, from - 1, row, to
end

---Replace the word under the cursor with a synonym picked from a list.
---@return nil
---@param nth integer|nil  # pick the Nth synonym directly, skipping the menu
function M.replace_under_cursor(nth)
  if not cfg().enable then
    return
  end
  local notify = require("lib.nvim.notify").create("[language.thesaurus]")
  local word, sr, sc, er, ec = M.word_under_cursor()
  if word == "" then
    notify.info("No word under cursor")
    return
  end
  local bufnr = api.nvim_get_current_buf()

  ---@param item string
  local function apply(item)
    if type(item) ~= "string" or item == "" then
      return
    end
    if not api.nvim_buf_is_valid(bufnr) then
      notify.warn("Replacement discarded: the buffer no longer exists")
      return
    end
    -- The span was captured before the lookup + menu wait, both unbounded by
    -- anything but the user; re-verify it still holds `word` right before
    -- writing -- same reasoning as spell/core/actions.lua's `replace_at`.
    local ok_get, current = pcall(api.nvim_buf_get_text, bufnr, sr, sc, er, ec, {})
    if not ok_get then
      notify.warn("Replacement discarded: the position is no longer valid")
      return
    end
    if table.concat(current, "\n") ~= word then
      notify.warn(("Replacement discarded: '%s' is no longer there"):format(word))
      return
    end
    local ok_set, err = pcall(api.nvim_buf_set_text, bufnr, sr, sc, er, ec, { item })
    if not ok_set then
      notify.error("Could not apply replacement: " .. tostring(err))
    end
  end

  M.synonyms(word, function(syns)
    if #syns == 0 then
      notify.info(("No synonyms for '%s'"):format(word))
      return
    end

    -- `3<leader>th` takes the third synonym without opening the menu, the way
    -- `3z=` takes the third spelling suggestion. The list already exists at
    -- this point; the menu was only ever the way to choose from it.
    --
    -- Out of range is reported rather than clamped: `z=` errors too, and
    -- silently substituting a different word than the one counted would be
    -- an edit you did not ask for.
    if nth and nth > 0 then
      if nth > #syns then
        notify.info(("Only %d synonym(s) for '%s'"):format(#syns, word))
        return
      end
      apply(syns[nth])
      return
    end

    require("ui.kit").select({
      items = syns,
      title = "Synonyms for '" .. word .. "'",
      on_select = apply,
    })
  end)
end

return M
