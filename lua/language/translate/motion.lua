---@module 'language.translate.motion'
---@brief Operator + visual mappings to translate a text object / selection.
---@description
--- Provides a `g@`-based operator (translate the text you move over, e.g.
--- `<lhs>ip` for a paragraph) and a visual-mode translator. The target language
--- is `translate.default_target` when set, otherwise chosen from
--- `translate.default_langs` via a small picker. These are rewrite-in-place
--- operators (like `gu`/`gq`), so they always replace — independent of
--- `translate.default_output` (which only affects `:Translate`). Idea from
--- pantran.nvim.

local api = vim.api

local M = {}

---@internal
---@return LanguageTranslateCfg
local function cfg()
  return require("language.config").get().translate
end

---Target language forced for the next operator/visual run, set by a
---per-language keymap. One-shot: consumed by the next `choose_target`, so a
---forced run never leaks into the following unforced one.
---@type string|nil
local forced_target = nil

---Force the target language for the next translate run.
---
--- The operator mapping cannot take a count for this -- a count there belongs
--- to the motion (`3<leader>tw` is three words, which is the point of an
--- operator) -- so picking a language is a separate key rather than a prefix.
---@param lang string|nil  # nil takes an earlier force back
---@return nil
function M.force_target(lang)
  forced_target = lang
end

---@internal
---Resolve the target language, then call `cb(lang, at)`. The picker stays open while the user edits elsewhere:
---`at` is where the span is by then.
---@param bufnr integer
---@param from integer[]  { row, column }, 0-based
---@param to integer[]    exclusive
---@param cb fun(lang: string, at: integer[])  -- at: { row, column, end row, end column }
---@return nil
local function choose_target(bufnr, from, to, cb)
  local c = cfg()
  local now = { from[1], from[2], to[1], to[2] }

  if forced_target then
    local lang = forced_target
    forced_target = nil
    cb(lang, now)
    return
  end

  if type(c.default_target) == "string" and c.default_target ~= "" then
    cb(c.default_target, now)
    return
  end
  local release = require("lib.nvim.buffer.hold")(bufnr, from, to)
  require("ui.kit").select({
    items = c.default_langs or { "EN", "DE" },
    title = "Translate to…",
    on_cancel = release,
    on_select = function(item)
      local at = release()
      if type(item) ~= "string" or item == "" then
        return
      end
      if not at then
        require("lib.nvim.notify")
          .create("[language.translate]")
          .warn("Nothing translated: the text changed while the language was chosen")
        return
      end
      cb(item, at)
    end,
  })
end

---@internal
---Translate a line range in `bufnr`, replacing it in place (rewrite operator).
---@param bufnr integer
---@param s integer
---@param e integer
---@return nil
local function translate_range(bufnr, s, e)
  local last = api.nvim_buf_get_lines(bufnr, e - 1, e, false)[1] or ""
  choose_target(bufnr, { s - 1, 0 }, { e - 1, #last }, function(lang, at)
    require("language.translate").run(lang, {
      output = "replace",
      scope = { kind = "selection", bufnr = bufnr, range = { s = at[1] + 1, e = at[3] + 1 } },
    })
  end)
end

---@internal
---Translate a precise character-wise region, replacing it in place (0-based,
---end-exclusive).
---@param bufnr integer
---@param sr integer
---@param sc integer
---@param er integer
---@param ec integer
---@return nil
local function translate_region(bufnr, sr, sc, er, ec)
  choose_target(bufnr, { sr, sc }, { er, ec }, function(lang, at)
    require("language.translate").run_region(lang, {
      bufnr = bufnr,
      sr = at[1],
      sc = at[2],
      er = at[3],
      ec = at[4],
      output = "replace",
    })
  end)
end

---@class Language.Translate.Span
---@field sr integer  # start row, 0-based
---@field sc integer  # start col, 0-based byte
---@field er integer  # end row, 0-based
---@field ec integer  # end col, 0-based byte, exclusive

---@internal
---Resolve two getpos-style positions into a bounding char-wise byte span using
---getregionpos (multibyte-safe). Returns 0-based rows/cols, end-exclusive, or
---nil when unavailable.
---@param pos1 integer[]
---@param pos2 integer[]
---@param mode_type string  "v" | "V" | "\22"
---@param exclusive? boolean  is `pos2` behind the last character (default: as 'selection' says)
---@return Language.Translate.Span|nil
local function region_bounds(pos1, pos2, mode_type, exclusive)
  if type(vim.fn.getregionpos) ~= "function" then
    return nil
  end
  local ok, segs =
    pcall(vim.fn.getregionpos, pos1, pos2, { type = mode_type, exclusive = exclusive })
  if not ok or type(segs) ~= "table" or #segs == 0 then
    return nil
  end
  local s = segs[1][1] -- {bufnum, lnum, col(1-based byte), off}
  local e = segs[#segs][2]
  -- getregionpos end col is the last byte (1-based, inclusive) → 0-based
  -- exclusive is that same number.
  return { sr = s[2] - 1, sc = s[3] - 1, er = e[2] - 1, ec = e[3] }
end

---operatorfunc target: translate the text spanned by the last motion.
---Char-wise motions translate the exact byte span; line/block motions use the
---line range.
---@param motion_type string  "line"|"char"|"block"
---@return nil
function M.operator(motion_type)
  local bufnr = api.nvim_get_current_buf()
  local a = api.nvim_buf_get_mark(bufnr, "[")
  local b = api.nvim_buf_get_mark(bufnr, "]")

  if motion_type == "char" then
    local p1 = { 0, a[1], a[2] + 1, 0 }
    local p2 = { 0, b[1], b[2] + 1, 0 }
    -- The '] mark is on the last character whatever 'selection' says.
    local span = region_bounds(p1, p2, "v", false)
    if span then
      translate_region(bufnr, span.sr, span.sc, span.er, span.ec)
      return
    end
  end

  local s, e = a[1], b[1]
  if s > e then
    s, e = e, s
  end
  translate_range(bufnr, s, e)
end

---Expr-mapping rhs for the normal-mode operator: arms operatorfunc, returns g@.
---@return string
function M.expr()
  vim.o.operatorfunc = "v:lua.require'language.translate.motion'.operator"
  return "g@"
end

---Translate the current visual selection. Char-wise (v) translates the exact
---byte span; line-wise (V) and block-wise fall back to the line range.
---@return nil
function M.visual()
  local bufnr = api.nvim_get_current_buf()
  local mode_type = vim.fn.mode()
  local p1 = vim.fn.getpos("v")
  local p2 = vim.fn.getpos(".")

  -- Leave visual mode so the range/marks are stable while the picker is open.
  api.nvim_feedkeys(api.nvim_replace_termcodes("<Esc>", true, false, true), "nx", false)

  if mode_type == "v" then
    local span = region_bounds(p1, p2, "v")
    if span then
      translate_region(bufnr, span.sr, span.sc, span.er, span.ec)
      return
    end
  end

  local s, e = p1[2], p2[2]
  if s > e then
    s, e = e, s
  end
  translate_range(bufnr, s, e)
end

return M
