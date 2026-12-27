---@module 'language.translate.office.xml'
---@brief Text runs of an OOXML part (PowerPoint / Word): collect them, put translated ones back.
---@description
--- A paragraph (`<a:p>` in PowerPoint, `<w:p>` in Word) is one sentence for the engine even when it is cut
--- into several runs (bold in the middle of a sentence): the texts of its runs are joined, with a numbered
--- placeholder `{k}` where one run ends and the next begins, and the translated text is split at those
--- placeholders again. Only the text inside `<a:t>` / `<w:t>` changes; every other byte of the part stays, so
--- formatting, fields (`w:instrText`), pictures, animations and relations are untouched.
---
--- A translation that lost, repeated or reordered a placeholder is never split guessing: the whole text goes
--- into the first run and the other runs of that paragraph become empty (no text is lost, the formatting of
--- that one paragraph is).
---
--- The module is pure (strings in, strings out) and has no XML parser: the parts are machine written, the
--- text elements never nest, and nothing but the text between a `t` tag and its end tag is read or written.

local M = {}

local ENTITIES = { amp = "&", lt = "<", gt = ">", quot = '"', apos = "'" }

---@internal
---@param cp integer
---@return string
local function utf8_char(cp)
  if cp < 0x80 then
    return string.char(cp)
  elseif cp < 0x800 then
    return string.char(0xC0 + math.floor(cp / 64), 0x80 + cp % 64)
  elseif cp < 0x10000 then
    return string.char(
      0xE0 + math.floor(cp / 4096),
      0x80 + math.floor(cp / 64) % 64,
      0x80 + cp % 64
    )
  end
  return string.char(
    0xF0 + math.floor(cp / 262144),
    0x80 + math.floor(cp / 4096) % 64,
    0x80 + math.floor(cp / 64) % 64,
    0x80 + cp % 64
  )
end

---Decode the five predefined entities and numeric references. An entity that is not known stays as written
---(`&foo;`), so it is written back as it was.
---@param s string
---@return string
function M.decode(s)
  return (
    s:gsub("&(#?[%w]+);", function(name)
      if ENTITIES[name] then
        return ENTITIES[name]
      end
      local hex = name:match("^#[xX](%x+)$")
      local dec = name:match("^#(%d+)$")
      local cp = hex and tonumber(hex, 16) or dec and tonumber(dec, 10)
      if cp and cp > 0 and cp <= 0x10FFFF and not (cp >= 0xD800 and cp <= 0xDFFF) then
        return utf8_char(cp)
      end
      return nil
    end)
  )
end

---Escape text for an element body.
---@param s string
---@return string
function M.encode(s)
  return (s:gsub("[&<>]", { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;" }))
end

---@class LanguageOfficeRun
---@field text string  -- decoded text of the run

---@class LanguageOfficePara
---@field runs string[]     -- decoded texts of the `t` elements, in order
---@field line? string      -- the text for the engine (nil: nothing to translate in this paragraph)
---@field slots? integer[]  -- indexes (into runs) of the runs that carry text, in order
---@field edges? { [1]: string, [2]: string }[]  -- leading / trailing white space of each slot

---@internal
---@param s string
---@return boolean
local function has_letter(s)
  -- A byte >= 128 is part of a multi-byte letter or symbol: worth translating; digits, space and ASCII
  -- punctuation alone are not.
  return s:find("[%a\128-\255]") ~= nil
end

---@internal
---@param para LanguageOfficePara
local function build_line(para)
  local slots, edges, parts = {}, {}, {}
  for i, t in ipairs(para.runs) do
    if t:find("%S") then
      slots[#slots + 1] = i
      edges[#edges + 1] = { t:match("^%s*"), t:match("%s*$") }
      parts[#parts + 1] = (t:gsub("^%s+", ""):gsub("%s+$", ""))
    end
  end
  local joined = {}
  for k, p in ipairs(parts) do
    if k > 1 then
      joined[#joined + 1] = "{" .. (k - 1) .. "}"
    end
    joined[#joined + 1] = p
  end
  local line = table.concat(joined)
  if not has_letter(line) or line:find("[\r\n]") then
    return
  end
  -- A `{n}` of the source itself would be taken for a placeholder: that paragraph is left as it is.
  for _, p in ipairs(parts) do
    if p:find("{%d+}") then
      return
    end
  end
  para.line, para.slots, para.edges = line, slots, edges
end

-- `<a:p>` / `<w:p>` but not `<a:pPr>`, `<w:pict>`, ... A Word paragraph that anchors a text box holds further
-- paragraphs inside it: each one has the parts of its body that no paragraph inside it takes.
---@internal
---@param xml string
---@return { prefix: string, at: integer, spans: integer[][] }[] paragraphs  -- in document order; spans: { from, to }
local function paragraphs(xml)
  local found, open, pos = {}, {}, 1
  while true do
    local s, e, slash, prefix, after = xml:find("<(/?)([aw]):p([ />])", pos)
    if not s then
      break
    end
    pos = e + 1
    local top = open[#open]
    if slash == "" then
      local stop = after == ">" and e or xml:find(">", e, true)
      if not stop then
        break
      end
      -- (`<w:p/>` and `<w:p .../>` have no body and no end tag)
      if after ~= "/" and xml:sub(stop - 1, stop - 1) ~= "/" then
        if top then
          top.spans[#top.spans + 1] = { top.from, s - 1 }
        end
        open[#open + 1] = { prefix = prefix, at = s, from = stop + 1, spans = {} }
      elseif top then
        top.spans[#top.spans + 1] = { top.from, s - 1 }
        top.from = stop + 1
      end
      pos = stop + 1
    elseif after == ">" and top and top.prefix == prefix then
      top.spans[#top.spans + 1] = { top.from, s - 1 }
      found[#found + 1] = top
      open[#open] = nil
      if open[#open] then
        open[#open].from = e + 1
      end
    end
  end
  table.sort(found, function(x, y)
    return x.at < y.at
  end)
  return found
end

---@internal
---@param prefix string
---@return string  -- the pattern of a `t` element: its attributes and its text
local function t_pattern(prefix)
  return "<" .. prefix .. ":t(%s?[^>/]*)>([^<]*)</" .. prefix .. ":t>"
end

---@internal
---@param xml string
---@param para { prefix: string, spans: integer[][] }
---@return string[] runs  -- decoded texts of the `t` elements of the paragraph
local function runs_of(xml, para)
  local runs = {}
  for _, span in ipairs(para.spans) do
    for _, text in xml:sub(span[1], span[2]):gmatch(t_pattern(para.prefix)) do
      runs[#runs + 1] = M.decode(text)
    end
  end
  return runs
end

---Collect the paragraphs of a part, in document order.
---@param xml string
---@return LanguageOfficePara[]
function M.collect(xml)
  local paras = {}
  for _, found in ipairs(paragraphs(xml)) do
    local runs = runs_of(xml, found)
    if #runs > 0 then
      local para = { runs = runs }
      build_line(para)
      paras[#paras + 1] = para
    end
  end
  return paras
end

-- Fullwidth braces: an engine translating into CJK likes to "localise" `{1}`; a space inside is common too.
local FW_OPEN = "\239\189\155"
local FW_CLOSE = "\239\189\157"

---Bring the placeholders an engine wrote back to the form `{n}`.
---@param translated string
---@return string
function M.normalize_placeholders(translated)
  local s = translated:gsub(FW_OPEN, "{"):gsub(FW_CLOSE, "}")
  return (s:gsub("{%s*(%d+)%s*}", "{%1}"))
end

---Split a translated line at the run placeholders.
---@param para LanguageOfficePara
---@param translated string
---@return string[]|nil segments  -- one per slot, or nil when a placeholder is missing, doubled or out of order
function M.split(para, translated)
  translated = M.normalize_placeholders(translated)
  local want = #para.slots - 1
  local segs, pos = {}, 1
  for k = 1, want do
    local s, e = translated:find("{" .. k .. "}", pos, true)
    if not s then
      return nil
    end
    segs[#segs + 1] = translated:sub(pos, s - 1)
    pos = e + 1
  end
  local rest = translated:sub(pos)
  if rest:find("{%d+}") then
    return nil
  end
  segs[#segs + 1] = rest
  return segs
end

---The new texts of all runs of a paragraph, from the translated line.
---@param para LanguageOfficePara
---@param translated string
---@return string[] texts  -- one per run (same count and order as para.runs)
function M.distribute(para, translated)
  local texts = {}
  for i, t in ipairs(para.runs) do
    texts[i] = t
  end
  local segs = M.split(para, translated)
  if not segs then
    -- Lost placeholders: all the text into the first run that had text, no word dropped.
    local flat = vim.trim((M.normalize_placeholders(translated):gsub("%s*{%d+}%s*", " ")))
    segs = { flat }
    for _ = 2, #para.slots do
      segs[#segs + 1] = ""
    end
  end
  for k, i in ipairs(para.slots) do
    local seg = vim.trim(segs[k] or "")
    if seg == "" then
      texts[i] = ""
    else
      texts[i] = para.edges[k][1] .. seg .. para.edges[k][2]
    end
  end
  return texts
end

---Put translated texts back. `translate` maps the line of a paragraph to its translation (or nil to leave the
---paragraph alone); the walk is the same as `collect`, so the paragraphs match one to one.
---@param xml string
---@param translate fun(line: string): string|nil
---@return string xml, integer changed
function M.apply(xml, translate)
  local edits, changed = {}, 0
  for _, found in ipairs(paragraphs(xml)) do
    local para = { runs = runs_of(xml, found) }
    if #para.runs > 0 then
      build_line(para)
    end
    local translated = para.line and translate(para.line)
    if translated then
      local texts = M.distribute(para, translated)
      local prefix, k = found.prefix, 0
      for _, span in ipairs(found.spans) do
        local new = xml:sub(span[1], span[2]):gsub(t_pattern(prefix), function(attrs, _)
          k = k + 1
          local text = texts[k]
          -- Word drops the white space around a run unless it is told to keep it.
          -- (DrawingML keeps it by itself and allows no such attribute on `a:t`.)
          if prefix == "w" and (text:find("^%s") or text:find("%s$")) then
            if not attrs:find("xml:space", 1, true) then
              attrs = attrs .. ' xml:space="preserve"'
            end
          end
          return "<" .. prefix .. ":t" .. attrs .. ">" .. M.encode(text) .. "</" .. prefix .. ":t>"
        end)
        if span[2] >= span[1] then
          edits[#edits + 1] = { from = span[1], to = span[2], new = new }
        end
      end
      changed = changed + 1
    end
  end
  -- The parts of a paragraph lie around those of the paragraphs inside it.
  table.sort(edits, function(x, y)
    return x.from < y.from
  end)
  local out, last = {}, 1
  for _, edit in ipairs(edits) do
    out[#out + 1] = xml:sub(last, edit.from - 1)
    out[#out + 1] = edit.new
    last = edit.to + 1
  end
  out[#out + 1] = xml:sub(last)
  return table.concat(out), changed
end

return M
