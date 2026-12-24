---@module 'language.spell.core.split'
---@brief Split code identifiers (CamelCase / snake_case / digits) into subwords.
---@description
--- Neovim's spell checker treats `getUserName` or `user_name` as single tokens
--- and flags them wholesale. This module breaks a flagged token into its
--- constituent subwords — each with its byte offset inside the original token —
--- so the caller can re-check only the real words and report precise spans.
--- Idea from spelunker.vim / fastspell / cspell.

local M = {}

---@class Language.Subword
---@field sub    string   -- the subword
---@field offset integer  -- 0-based byte offset within the original word

---@internal
---One entry per character: where it starts, and whether it is an upper or lower case letter, or no letter ("").
---A byte pattern sees two non-letters in every umlaut and cut `Änderung` down to `nderung`.
---@param word string
---@return { pos: integer, case: "u"|"l"|"" }[]
local function chars(word)
  local out = {}
  for pos, char in word:gmatch("()([%z\1-\127\194-\244][\128-\191]*)") do
    local case = ""
    if #char == 1 then
      case = char:match("%u") and "u" or char:match("%l") and "l" or ""
    elseif vim.fn.charclass(char) == 2 then
      case = vim.fn.tolower(char) ~= char and "u" or "l"
    end
    out[#out + 1] = { pos = pos, case = case }
  end
  return out
end

---@internal
---`split` for a word with characters outside ASCII: the same boundaries, by character.
---@param word string
---@return Language.Subword[]
local function split_chars(word)
  local out = {}
  local list = chars(word)
  local start ---@type integer|nil
  local function close(stop)
    if start then
      out[#out + 1] = { sub = word:sub(start, stop), offset = start - 1 }
      start = nil
    end
  end
  for i, c in ipairs(list) do
    local prev, nxt = list[i - 1], list[i + 1]
    if c.case == "" then
      close(c.pos - 1)
    else
      if
        start
        and c.case == "u"
        and (prev.case == "l" or (prev.case == "u" and nxt ~= nil and nxt.case == "l"))
      then
        close(c.pos - 1)
      end
      start = start or c.pos
    end
  end
  close(#word)
  return out
end

---@internal
---Split a maximal alphabetic run into CamelCase/PascalCase pieces.
---Boundaries: lower→upper (`getName`), and UPPER→Upperlower (`HTTPServer`).
---@param run string
---@param base integer   0-based offset of `run` within the original word
---@param out Language.Subword[]  appended to in place
---@return nil
local function split_alpha(run, base, out)
  local start = 1
  local len = #run
  for i = 2, len do
    local prev = run:sub(i - 1, i - 1)
    local cur = run:sub(i, i)
    local nxt = run:sub(i + 1, i + 1)
    local boundary = false
    -- lower/digit → Upper  (getName → get|Name)
    if prev:match("%l") and cur:match("%u") then
      boundary = true
    -- Upper → Upper followed by lower  (HTTPServer → HTTP|Server)
    elseif prev:match("%u") and cur:match("%u") and nxt:match("%l") then
      boundary = true
    end
    if boundary then
      out[#out + 1] = { sub = run:sub(start, i - 1), offset = base + start - 1 }
      start = i
    end
  end
  out[#out + 1] = { sub = run:sub(start), offset = base + start - 1 }
end

---Split a token into subwords. Separators (`_`, `-`, digits, other non-letters)
---delimit alphabetic runs; each run is further split on CamelCase boundaries.
---@param word string
---@return Language.Subword[]
function M.split(word)
  if word:find("[\128-\255]") then
    return split_chars(word)
  end
  ---@type Language.Subword[]
  local out = {}
  local i = 1
  local n = #word
  while i <= n do
    local c = word:sub(i, i)
    if c:match("%a") then
      local j = i
      while j <= n and word:sub(j, j):match("%a") do
        j = j + 1
      end
      split_alpha(word:sub(i, j - 1), i - 1, out)
      i = j
    else
      i = i + 1
    end
  end
  return out
end

---Is the token compound (worth splitting)? Cheap pre-check to skip re-work on
---plain words.
---@param word string
---@return boolean
function M.is_compound(word)
  -- contains a separator/digit, or a camelCase boundary
  if word:find("[%_%-%d]") then
    return true
  end
  return word:find("%l%u") ~= nil or word:find("%u%u%l") ~= nil
end

return M
