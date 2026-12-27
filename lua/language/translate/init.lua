---@module 'language.translate'
---@brief Translate domain entry point: scope → provider → output.
---@description
--- Keyless Google provider by default, async and cancellable, over the shared
--- scope model. Default output is `popup` (read-only, non-mutating) — see
--- `:Translate` vs `:TranslateReplace` in bindings/usrcmds.lua: `:Translate`
--- shows the result without touching the buffer; `:TranslateReplace` forces
--- `replace`. `--nocode` (replace mode only) translates only the prose ranges
--- of a selection (fenced/inline code preserved), applied bottom-up so line
--- numbers stay valid across replacements.

require("language.@types")
require("language.translate.@types")

local api = vim.api

local notify = require("lib.nvim.notify").create("[language.translate]")
local registry = require("language.translate.providers.registry")
local output = require("language.translate.output")
local filter = require("language.translate.filter")
local indent = require("language.translate.indent")

local M = {}

---In-flight jobs, cancelled when a new run starts.
---@type Language.Job[]
local active = {}

---@internal
---@return LanguageTranslateCfg
local function cfg()
  return require("language.config").get().translate
end

---@internal
---Cancel any in-flight jobs.
---@return nil
local function cancel_active()
  for _, j in ipairs(active) do
    pcall(j.cancel)
  end
  active = {}
end

---@internal
---@return Language.Translate.Asked
local function asked_here()
  return { win = api.nvim_get_current_win(), buf = api.nvim_get_current_buf() }
end

---@internal
---Hold a span while the engine works. It moves along with edits around it; the returned function lets go of it and
---says where it is by now, or nil when it was changed or deleted, or the buffer was read again.
---@param bufnr integer
---@param from integer[]  { row, column }, 0-based
---@param to integer[]    exclusive
---@return fun(): integer[]|nil release  { row, column, end row, end column }
local function hold_span(bufnr, from, to)
  local release = require("lib.nvim.buffer.hold")(bufnr, from, to)
  -- a run that is superseded lets go, too
  active[#active + 1] = { cancel = release }
  return release
end

---@internal
---The same for whole lines: text added to the first or the last one changes them.
---@param bufnr integer
---@param s integer  1-based inclusive
---@param e integer  1-based inclusive
---@return fun(): integer|nil, integer|nil release  the first and the last line
local function hold_lines(bufnr, s, e)
  local function length(lnum)
    return #(api.nvim_buf_get_lines(bufnr, lnum - 1, lnum, false)[1] or "")
  end
  local release = hold_span(bufnr, { s - 1, 0 }, { e - 1, length(e) })
  return function()
    local at = release()
    if not at or at[2] ~= 0 or at[4] ~= length(at[3] + 1) then
      return nil, nil
    end
    return at[1] + 1, at[3] + 1
  end
end

---@internal
---A finished translation that has no place any more: kept in a buffer, and the user is told which.
---@param bufnr integer  the buffer it was meant for
---@param lines string[]
---@return nil
local function keep(bufnr, lines)
  local why = api.nvim_buf_is_valid(bufnr) and "the text changed while translating"
    or "the buffer no longer exists"
  local buf = api.nvim_create_buf(true, false)
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  notify.warn(("Translation not written, %s; it is in :buffer %d"):format(why, buf))
end

---Translate a precise character-wise region and (for replace) set the exact
---byte span. Coordinates are 0-based rows and byte columns, end-exclusive —
---the shape returned by `nvim_buf_get_text` / accepted by `nvim_buf_set_text`.
---@param target string
---@param opts { bufnr: integer, sr: integer, sc: integer, er: integer, ec: integer, output?: LanguageTranslateOutput }
---@return nil
function M.run_region(target, opts)
  if type(target) ~= "string" or target == "" then
    notify.warn("Please specify a target language")
    return
  end
  local bufnr = opts.bufnr
  if not api.nvim_buf_is_valid(bufnr) then
    return
  end
  local c = cfg()
  local provider, err = registry.resolve(c)
  if not provider then
    notify.error(err or "no translate engine available")
    return
  end

  local ok_get, lines = pcall(api.nvim_buf_get_text, bufnr, opts.sr, opts.sc, opts.er, opts.ec, {})
  if not ok_get or type(lines) ~= "table" or #lines == 0 then
    notify.warn("Could not read the selected region")
    return
  end

  cancel_active()
  local mode = opts.output or c.default_output or "popup"
  local asked = asked_here()
  local release = (mode == "replace" or mode == "insert")
    and hold_span(bufnr, { opts.sr, opts.sc }, { opts.er, opts.ec })

  local job = provider.translate(lines, target, nil, c, function(ok, result)
    local at = release and release() or nil
    if not ok then
      notify.error(tostring(result))
      return
    end
    ---@cast result string[]
    if release and not at then
      keep(bufnr, result)
      return
    end
    if at and mode == "replace" then
      local ok_set, set_err =
        pcall(api.nvim_buf_set_text, bufnr, at[1], at[2], at[3], at[4], result)
      if not ok_set then
        -- ('modifiable' is off) it goes into the history all the same, where it can be fetched
        notify.error("Could not write translation: " .. tostring(set_err))
      end
    else
      output.apply(mode, result, {
        bufnr = bufnr,
        s = (at and at[1] or opts.sr) + 1,
        e = (at and at[3] or opts.er) + 1,
        target = target,
        asked = asked,
      })
    end
    require("language.translate.history").record({ input = lines, output = result, target = target })
  end)
  if job then
    active[#active + 1] = job
  end
end

---@internal
---Resolve a scope to a concrete { bufnr, s, e } line range on an open buffer.
---@param scope LanguageScope|nil
---@return integer|nil bufnr, integer s, integer e
local function scope_range(scope)
  local bufnr = (scope and scope.bufnr) or api.nvim_get_current_buf()
  if not api.nvim_buf_is_valid(bufnr) then
    return nil, 0, 0
  end
  local total = api.nvim_buf_line_count(bufnr)
  if scope and (scope.kind == "selection" or scope.kind == "visible") and scope.range then
    return bufnr, math.max(1, scope.range.s), math.min(total, scope.range.e)
  end
  -- buffer (default). A cwd/path scope never reaches here: `M.run` (and the
  -- command layer before it) hands it to `run_files` before this call.
  return bufnr, 1, total
end

---@internal
---Translate a range and deliver via `mode`.
---@param provider LanguageTranslateProvider
---@param bufnr integer
---@param s integer
---@param e integer
---@param target string
---@param mode LanguageTranslateOutput
---@return nil
local function translate_range(provider, bufnr, s, e, target, mode)
  local lines = api.nvim_buf_get_lines(bufnr, s - 1, e, false)
  local dedented, indents = indent.strip(lines)
  local asked = asked_here()
  local release = (mode == "replace" or mode == "insert") and hold_lines(bufnr, s, e)
  local jobref
  jobref = provider.translate(dedented, target, nil, cfg(), function(ok, result)
    local first, last = s, e ---@type integer|nil, integer|nil
    if release then
      first, last = release()
    end
    if not ok then
      notify.error(tostring(result))
      return
    end
    ---@cast result string[]
    result = indent.restore(result, indents)
    if not first or not last then
      keep(bufnr, result)
      return
    end
    output.apply(
      mode,
      result,
      { bufnr = bufnr, s = first, e = last, target = target, asked = asked }
    )
    require("language.translate.history").record({ input = lines, output = result, target = target })
  end)
  if jobref then
    active[#active + 1] = jobref
  end
end

---@internal
---Translate the cue text of an SRT/WebVTT range and deliver via `mode`. Index,
---timing and header lines are copied, not sent (see `translate/subtitle.lua`).
---@param provider LanguageTranslateProvider
---@param bufnr integer
---@param s integer
---@param e integer
---@param target string
---@param mode LanguageTranslateOutput
---@param kind "srt"|"vtt"
---@return nil
local function translate_subtitle(provider, bufnr, s, e, target, mode, kind)
  local subtitle = require("language.translate.subtitle")
  local all = api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local lines = api.nvim_buf_get_lines(bufnr, s - 1, e, false)
  local asked = asked_here()
  local release = (mode == "replace" or mode == "insert") and hold_lines(bufnr, s, e)
  local jobref = subtitle.translate(provider, all, kind, target, cfg(), function(ok, result, info)
    local first, last = s, e ---@type integer|nil, integer|nil
    if release then
      first, last = release()
    end
    if not ok then
      notify.error(tostring(result))
      return
    end
    ---@cast result string[]
    -- Nothing went to the engine (only index/timing lines selected, or cues
    -- without words): the source must not be shown as its own translation.
    if info and info.sent == 0 then
      notify.info("no subtitle cue text in the range; nothing was translated")
      return
    end
    if not first or not last then
      keep(bufnr, result)
      return
    end
    if info and info.kept > 0 then
      notify.warn(
        ("%d subtitle cue(s) kept in the source language (the engine broke a tag)"):format(
          info.kept
        )
      )
    end
    output.apply(
      mode,
      result,
      { bufnr = bufnr, s = first, e = last, target = target, asked = asked }
    )
    require("language.translate.history").record({ input = lines, output = result, target = target })
  end, { s = s, e = e })
  if jobref then
    active[#active + 1] = jobref
  end
end

---@internal
---Translate the prose sub-ranges of [s,e] (skip code), replacing bottom-up.
---@param provider LanguageTranslateProvider
---@param bufnr integer
---@param s integer
---@param e integer
---@param target string
---@return nil
local function translate_nocode(provider, bufnr, s, e, target)
  local ranges = filter.translatable_ranges(bufnr, s, e)
  if #ranges == 0 then
    notify.info("No translatable text found (fenced/inline code skipped)")
    return
  end

  -- Translate all ranges concurrently, collect, then apply bottom-up so
  -- earlier (higher-line) replacements don't shift later indices.
  local pending = #ranges
  ---@type table<integer, string[]>
  local results = {}
  ---@type table<integer, string[]>
  local indents = {}
  ---@type table<integer, fun(): integer|nil, integer|nil>
  local releases = {}
  local before = api.nvim_buf_get_lines(bufnr, s - 1, e, false)

  for idx = 1, #ranges do
    local r = ranges[idx]
    local lines = api.nvim_buf_get_lines(bufnr, r.s - 1, r.e, false)
    releases[idx] = hold_lines(bufnr, r.s, r.e)
    local dedented
    dedented, indents[idx] = indent.strip(lines)
    local jobref
    jobref = provider.translate(dedented, target, nil, cfg(), function(ok, result)
      pending = pending - 1
      if ok then
        ---@cast result string[]
        results[idx] = indent.restore(result, indents[idx])
      else
        notify.error(tostring(result))
      end
      if pending == 0 then
        ---@type table<integer, integer>, table<integer, integer>
        local first, last = {}, {}
        for i = 1, #ranges do
          first[i], last[i] = releases[i]()
        end
        -- Every request failed (each already reported): nothing to write or keep.
        if next(results) == nil then
          return
        end
        -- All or nothing: with one range changed, the user gets the whole translation in a buffer instead.
        for i = 1, #ranges do
          if not first[i] then
            for k = #ranges, 1, -1 do
              if results[k] then
                before = vim.list_extend(
                  vim.list_extend(vim.list_slice(before, 1, ranges[k].s - s), results[k]),
                  before,
                  ranges[k].e - s + 2
                )
              end
            end
            keep(bufnr, before)
            return
          end
        end
        for i = #ranges, 1, -1 do
          if results[i] then
            output.apply("replace", results[i], { bufnr = bufnr, s = first[i], e = last[i] })
          end
        end
      end
    end)
    if jobref then
      active[#active + 1] = jobref
    end
  end
end

---Run a translation.
---@param lang string
---@param opts LanguageTranslateRunOpts|nil
---@return nil
function M.run(lang, opts)
  opts = opts or {}

  if type(lang) ~= "string" or lang == "" then
    notify.warn("Please specify a target language, e.g. :Translate EN")
    return
  end

  local scope = opts.scope

  -- A cwd/path scope is whole files, not a buffer range: it goes the same
  -- way the command sends it, through `run_files` (a directory opens the
  -- picker, a single file is translated directly). The Lua facade
  -- (`require("language").translate`) reaches here with such a scope.
  if scope and (scope.kind == "cwd" or scope.kind == "path") then
    local target, terr = require("language.translate.files").target(scope)
    if not target then
      notify.error(("Translate: %s"):format(terr))
      return
    end
    local files_mode = opts.files or (opts.output == "replace" and "replace" or nil)
    M.run_files(
      lang,
      { dir = target.dir, file = target.file, mode = files_mode, force = opts.force }
    )
    return
  end

  local c = cfg()
  local provider, err = registry.resolve(c)
  if not provider then
    notify.error(err or "no translate engine available")
    return
  end

  -- A word is a character region, not a line range, so it does not go through
  -- `scope_range` at all -- it goes through `run_region`, which already exists
  -- for exactly this shape and is what the operator maps use. Rounding a word
  -- up to its line would translate the line, which is a different command.
  if scope and scope.kind == "cword" then
    -- Bound before it is tested rather than after: a guard on the *field*
    -- narrows nothing for a later read of it, and the four reads below would
    -- each be an unchecked nil (`need-check-nil` x4, found by the LuaLS scan
    -- after a green suite).
    local r = scope.region
    if not r then
      notify.warn("No word under the cursor")
      return
    end
    M.run_region(lang, {
      bufnr = scope.bufnr or api.nvim_get_current_buf(),
      sr = r.sr,
      sc = r.sc,
      er = r.er,
      ec = r.ec,
      output = opts.output,
    })
    return
  end

  local bufnr, s, e = scope_range(scope)
  if not bufnr then
    notify.warn("Current buffer is invalid")
    return
  end

  -- A new run supersedes any in-flight one.
  cancel_active()

  local mode = opts.output or c.default_output or "popup"
  local nocode = opts.nocode
  if nocode == nil then
    nocode = c.nocode_default
  end

  local subtitle_kind = require("language.translate.subtitle").detect(
    api.nvim_buf_get_name(bufnr),
    vim.bo[bufnr].filetype,
    api.nvim_buf_get_lines(bufnr, 0, -1, false)
  )
  if subtitle_kind then
    -- Always: timestamps must never be translated, so `--nocode` is not asked.
    translate_subtitle(provider, bufnr, s, e, lang, mode, subtitle_kind)
  elseif nocode and mode == "replace" then
    translate_nocode(provider, bufnr, s, e, lang)
  else
    translate_range(provider, bufnr, s, e, lang, mode)
  end
end

---Translate files for a cwd/path scope: `opts.dir` opens a multi-select
---picker over that directory, `opts.file` translates that one file directly.
---@see language.translate.files
---@param lang string
---@param opts { dir?: string, file?: string, mode?: string, force?: boolean }
---@return nil
function M.run_files(lang, opts)
  require("language.translate.files").run(lang, opts)
end

return M
