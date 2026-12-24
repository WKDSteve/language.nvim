---@module 'language.spell.core.actions'
---@brief Buffer-mutating operations on spell issues (pure, guarded, ok/err).
---@description
--- All actions validate the target buffer and return `ok, err` — no silent
--- failures, no notifications (that is the UI layer's job). Replacements use
--- byte columns from the issue; callers re-scan afterwards so shifted columns
--- of later issues on the same line never go stale.

local api = vim.api

local cache = require("language.spell.core.cache")

local M = {}

---@internal
---@param bufnr integer|nil
---@return boolean
local function editable(bufnr)
  return type(bufnr) == "number" and api.nvim_buf_is_valid(bufnr) and api.nvim_buf_is_loaded(bufnr)
end

---Hold the word of `issue` while a menu is open. The returned function gives the issue at its present position; with
---`lost` set when the word was changed or deleted meanwhile, `replace_at` then refuses it.
---@param issue LanguageSpellIssue
---@return fun(): LanguageSpellIssue
function M.hold(issue)
  local function as_it_was()
    return issue
  end
  if issue.lost or not editable(issue.bufnr) or not issue.end_col then
    return as_it_was
  end
  local row, from, to = issue.lnum - 1, issue.col - 1, issue.end_col - 1
  local ok, text = pcall(api.nvim_buf_get_text, issue.bufnr, row, from, row, to, {})
  -- not where the scan saw it: nothing to hold, `replace_at` says so
  if not ok or text[1] ~= issue.word then
    return as_it_was
  end
  local release = require("lib.nvim.buffer.hold")(issue.bufnr, { row, from }, { row, to })
  return function()
    local at = release()
    if at and at[1] == row and at[2] == from then
      return issue
    end
    return vim.tbl_extend("force", issue, at and {
      lnum = at[1] + 1,
      col = at[2] + 1,
      end_col = at[4] + 1,
    } or { lost = true })
  end
end

---Replace the exact word occurrence described by `issue` with `word`.
---@param issue LanguageSpellIssue
---@param word string
---@return boolean ok, string|nil err
function M.replace_at(issue, word)
  if not editable(issue.bufnr) then
    return false, "issue is not in an editable buffer"
  end
  if type(word) ~= "string" or word == "" then
    return false, "invalid replacement"
  end
  if issue.lost then
    return false, ("'%s' is gone or was changed; not replaced with '%s'"):format(issue.word, word)
  end
  local lnum = issue.lnum - 1

  -- The issue's byte range was computed by a scan that can be arbitrarily
  -- stale by the time this runs: the caller (item_menu.lua) holds the word only
  -- from the moment its menu opens, and the buffer may have changed before
  -- (an edit in another window, an LSP fix, undo). Re-verify the range
  -- still holds `issue.word` right before writing; otherwise the range may
  -- now denote unrelated text and a blind `nvim_buf_set_text` would silently
  -- overwrite it instead of failing loudly.
  local ok_get, current =
    pcall(api.nvim_buf_get_text, issue.bufnr, lnum, issue.col - 1, lnum, issue.end_col - 1, {})
  if not ok_get then
    return false, "issue position is no longer valid (buffer changed)"
  end
  if table.concat(current, "\n") ~= issue.word then
    return false, "issue is stale: buffer text changed since the scan"
  end

  local ok, err = pcall(
    api.nvim_buf_set_text,
    issue.bufnr,
    lnum,
    issue.col - 1,
    lnum,
    issue.end_col - 1,
    { word }
  )
  if not ok then
    return false, tostring(err)
  end
  return true, nil
end

---@internal
---Is the character part of a word? ASCII as `%w` says; of the others the letters (class 2 of `charclass()`: `ß`,
---`Ü`, `é`), not the quotes, dashes and blanks above 0x7F.
---@param char string|nil
---@return boolean
local function is_word_char(char)
  if not char or char == "" then
    return false
  end
  if #char == 1 then
    return char:match("%w") ~= nil
  end
  return vim.fn.charclass(char) == 2
end

local FIRST_CHAR = "^[%z\1-\127\194-\244][\128-\191]*"
local LAST_CHAR = "[%z\1-\127\194-\244][\128-\191]*$"

---@internal
---Replace the whole-word occurrences of `from` in one line. Not with `%f[%w]`: a frontier takes every byte of an
---umlaut for the end of a word, so it found `Gr` inside `Größe` and never found `Übung`.
---@param line string
---@param from string
---@param word string
---@return string line, integer count
local function replace_words(line, from, word)
  local starts, ends = is_word_char(from:match(FIRST_CHAR)), is_word_char(from:match(LAST_CHAR))
  local out, count, kept, init = {}, 0, 1, 1
  while true do
    local s, e = line:find(from, init, true)
    if not s then
      break
    end
    -- the few bytes next to the match are enough for one character
    local before = line:sub(math.max(1, s - 4), s - 1):match(LAST_CHAR)
    local after = line:sub(e + 1, e + 4):match(FIRST_CHAR)
    if (starts and is_word_char(before)) or (ends and is_word_char(after)) then
      init = s + 1
    else
      out[#out + 1] = line:sub(kept, s - 1)
      out[#out + 1] = word
      count, kept, init = count + 1, e + 1, e + 1
    end
  end
  out[#out + 1] = line:sub(kept)
  return table.concat(out), count
end

---Replace every whole-word occurrence of `issue.word` with `word` in `bufnr`.
---@param bufnr integer
---@param from string
---@param word string
---@return boolean ok, integer|string count_or_err
function M.replace_all_in_buffer(bufnr, from, word)
  if not editable(bufnr) then
    return false, "not an editable buffer"
  end
  if type(from) ~= "string" or from == "" or type(word) ~= "string" then
    return false, "invalid arguments"
  end

  local lines = api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local count = 0
  for i = 1, #lines do
    local new, n = replace_words(lines[i], from, word)
    if n > 0 then
      lines[i] = new
      count = count + n
    end
  end
  if count > 0 then
    local ok, err = pcall(api.nvim_buf_set_lines, bufnr, 0, -1, false, lines)
    if not ok then
      return false, tostring(err)
    end
  end
  return true, count
end

---Add a word to the dictionary. With `use_spellfile` (default) this persists to
---the native spellfile like `zg`; otherwise it stays session-only like `zG`.
---@param word string
---@return boolean ok, string|nil err
function M.add_to_dict(word)
  if type(word) ~= "string" or word == "" then
    return false, "empty word"
  end
  local use_spellfile = require("language.config").get().spell.dictionary.use_spellfile
  -- `:spellgood`  writes to the spellfile (persistent, like zg)
  -- `:spellgood!` adds to the internal word list only (session, like zG)
  -- Table form (`nvim_cmd`) passes `word` as a real argv element, not a
  -- string spliced into a command line -- `issue.word` can come from a
  -- cwd/path scan of files this plugin did not author (cspell/codespell/
  -- typos output), so a flagged "word" containing e.g. `|` must not be able
  -- to chain a second Ex command the way `cmd .. word` would have allowed.
  local ok, err = pcall(function()
    vim.cmd({
      cmd = "spellgood",
      bang = not use_spellfile,
      args = { word },
      mods = { silent = true },
    })
  end)
  if not ok then
    return false, tostring(err)
  end
  -- The text is unchanged, so its cached scan would go on listing the word.
  cache.clear()
  return true, nil
end

return M
