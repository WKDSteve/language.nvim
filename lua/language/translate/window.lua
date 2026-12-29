---@module 'language.translate.window'
---@brief Interactive translation window (type source, see live translation).
---@description
--- Two stacked floating windows: an editable input (top) and a read-only output
--- (bottom). Typing debounces a translation via the configured engine and fills
--- the output. Idea from pantran.nvim.
---
--- Actions are NORMAL-mode keys (press <Esc> first) so insert-mode typing keeps
--- its native keys. By default: <C-l> retarget, <C-r> reverse/round-trip,
--- <C-h> history, <C-y> copy; close with q / <Esc> (normal) or <C-c> (insert).
--- `translate.keymaps.window` changes or switches off each of them.

local api = vim.api

local M = {}

---@class Language.Translate.WinState
---@field input_buf integer|nil
---@field input_win integer|nil
---@field output_buf integer|nil
---@field output_win integer|nil
---@field target string|nil
---@field refresh_debounce Lib.Debounce.Handle|nil
---@field job Language.Job|nil
---@field message boolean|nil  # the output shows a message ("…", an error), not a translation

---@type Language.Translate.WinState
local state = {}

---@internal
---@return LanguageTranslateCfg
local function cfg()
  return require("language.config").get().translate
end

---@internal
---@param win integer|nil
---@return boolean
local function win_valid(win)
  return win ~= nil and api.nvim_win_is_valid(win)
end

---Tear down the window and all its resources (idempotent).
---@return nil
function M.close()
  if state.refresh_debounce then
    state.refresh_debounce.cancel()
    state.refresh_debounce = nil
  end
  if state.job then
    pcall(state.job.cancel)
  end
  for _, win in ipairs({ state.input_win, state.output_win }) do
    if win_valid(win) then
      pcall(api.nvim_win_close, win, true)
    end
  end
  state = {}
end

---@return boolean
function M.is_open()
  return win_valid(state.input_win) or win_valid(state.output_win)
end

---Internal state accessor (for tests).
---@return Language.Translate.WinState
function M._state()
  return state
end

---@internal
---Set the output window's lines (read-only buffer).
---@param lines string[]
---@param message? boolean  # not a translation: not to be copied, recorded or translated back
---@return nil
local function set_output(lines, message)
  if not (state.output_buf and api.nvim_buf_is_valid(state.output_buf)) then
    return
  end
  state.message = message
  api.nvim_set_option_value("modifiable", true, { buf = state.output_buf })
  api.nvim_buf_set_lines(state.output_buf, 0, -1, false, lines)
  api.nvim_set_option_value("modifiable", false, { buf = state.output_buf })
end

---Translate the current input immediately into the output window.
---@return nil
function M.refresh()
  if not (state.input_buf and api.nvim_buf_is_valid(state.input_buf)) then
    return
  end
  -- Whatever is on its way belongs to an older input.
  if state.job then
    pcall(state.job.cancel)
    state.job = nil
  end
  local lines = api.nvim_buf_get_lines(state.input_buf, 0, -1, false)
  if #lines == 0 or (#lines == 1 and lines[1] == "") then
    set_output({})
    return
  end

  local provider, err = require("language.translate.providers.registry").resolve(cfg())
  if not provider then
    set_output({ "(" .. (err or "no engine") .. ")" }, true)
    return
  end

  set_output({ "…" }, true)
  local function on_result(ok, result, info)
    if not M.is_open() then
      return
    end
    if ok and info and info.sent == 0 then
      -- Subtitle input without any cue text: the source is not a translation.
      set_output({ "(no subtitle cue text to translate)" }, true)
    elseif ok then
      ---@cast result string[]
      set_output(result)
    else
      set_output(vim.split("(error: " .. tostring(result) .. ")", "\n", { plain = true }), true)
    end
  end
  -- Subtitle text (SRT/WebVTT) in the input: only the cue text goes out.
  local subtitle = require("language.translate.subtitle")
  local kind = subtitle.sniff(lines)
  if kind then
    state.job = subtitle.translate(provider, lines, kind, state.target, cfg(), on_result)
  else
    state.job = provider.translate(lines, state.target, nil, cfg(), on_result)
  end
end

---@internal
---Debounced refresh on input change.
---@return nil
local function on_change()
  -- The delay is fixed: `translate` has no debounce setting.
  if not state.refresh_debounce then
    state.refresh_debounce = require("lib.nvim.debounce").new(M.refresh, 300)
  end
  state.refresh_debounce.call()
end

---Update the target language and re-translate.
---@param target string
---@return nil
function M.retarget(target)
  if type(target) ~= "string" or target == "" then
    return
  end
  state.target = target
  if win_valid(state.input_win) then
    pcall(api.nvim_win_set_config, state.input_win, { title = " Translate → " .. target .. " " })
  end
  M.refresh()
end

---@internal
---Open a picker to change the target language.
---@return nil
local function pick_retarget()
  local asked = state
  require("ui.kit").select({
    items = cfg().default_langs or { "EN", "DE" },
    title = "Translate to…",
    on_select = function(item)
      -- another translation window than the one it was asked in has its own language
      if state == asked and type(item) == "string" and item ~= "" then
        M.retarget(item)
      end
    end,
  })
end

---Reverse / round-trip: promote the current translation to the input, then pick
---a new target so it can be translated back (or onward).
---@return nil
function M.reverse()
  if not (state.output_buf and api.nvim_buf_is_valid(state.output_buf)) then
    return
  end
  if not (state.input_buf and api.nvim_buf_is_valid(state.input_buf)) then
    return
  end
  local out = api.nvim_buf_get_lines(state.output_buf, 0, -1, false)
  if state.message or #out == 0 or (#out == 1 and out[1] == "") then
    return
  end
  api.nvim_buf_set_lines(state.input_buf, 0, -1, false, out)
  pick_retarget()
end

---Open the translation-history picker; load the chosen entry into the window.
---@return nil
function M.history()
  local asked = state
  require("language.translate.history").pick(function(entry)
    if state ~= asked or not (state.input_buf and api.nvim_buf_is_valid(state.input_buf)) then
      return
    end
    api.nvim_buf_set_lines(state.input_buf, 0, -1, false, entry.input or {})
    M.retarget(entry.target)
  end)
end

---@internal
---Copy the translation to the clipboard and record it in the history.
---@return nil
local function copy()
  local input = api.nvim_buf_get_lines(state.input_buf, 0, -1, false)
  local out = api.nvim_buf_get_lines(state.output_buf, 0, -1, false)
  local text = table.concat(out, "\n")
  if state.message or text == "" then
    require("lib.nvim.notify").create("[language.translate]").warn("No translation to copy yet")
    return
  end
  pcall(vim.fn.setreg, "+", text)
  pcall(vim.fn.setreg, '"', text)
  require("language.translate.history").record({
    input = input,
    output = out,
    target = state.target,
  })
  require("lib.nvim.notify").create("[language.translate]").info("Translation copied")
end

---@internal
---Bind the window's keys (`translate.keymaps.window`) on the input buffer.
---@param buf integer
---@return nil
local function bind_keys(buf)
  local spec = require("language.translate.window_keys")
  local run = {
    close = { M.close, "Close the translate window" },
    close_insert = { M.close, "Close the translate window" },
    retarget = { pick_retarget, "Change the target language" },
    reverse = { M.reverse, "Use the translation as the new input" },
    history = { M.history, "Open the translation history" },
    copy = { copy, "Copy the translation" },
  }
  local actions = {}
  for name, def in pairs(run) do
    actions[name] = {
      default = require("language.config.DEFAULTS").translate.keymaps.window[name],
      mode = spec.MODES[name],
      rhs = def[1],
      desc = def[2],
      opts = { nowait = true, silent = true },
    }
  end
  local user = (cfg().keymaps or {}).window
  require("lib.nvim.bindings.keymap").register(
    "language",
    { order = spec.ORDER, actions = actions },
    user,
    { buffer = buf, surface = "translate_window" }
  )
end

---@internal
---Create the two floating windows for `target`, prefilled with `source_lines`.
---@param target string
---@param source_lines string[]|nil
---@return nil
local function launch(target, source_lines)
  M.close()
  state.target = target

  local width = math.max(30, math.floor(vim.o.columns * 0.6))
  local height = math.max(3, math.floor(vim.o.lines * 0.25))
  local col = math.floor((vim.o.columns - width) / 2)
  local row = math.floor((vim.o.lines - (2 * height + 4)) / 2)

  state.input_buf = api.nvim_create_buf(false, true)
  state.output_buf = api.nvim_create_buf(false, true)
  api.nvim_set_option_value("modifiable", false, { buf = state.output_buf })
  if source_lines and #source_lines > 0 then
    api.nvim_buf_set_lines(state.input_buf, 0, -1, false, source_lines)
  end

  local open = require("language.translate.frame").open
  local border = require("language.config").get().translate.border
  local warned = false
  -- once for the two windows
  local function warn(message)
    if not warned then
      warned = true
      require("lib.nvim.notify").create("[language]").warn("translate." .. message)
    end
  end
  state.output_win = open(state.output_buf, false, {
    relative = "editor",
    width = width,
    height = height,
    col = col,
    row = row + height + 2,
    style = "minimal",
    zindex = 50,
  }, border, " translation ", warn)
  state.input_win = open(state.input_buf, true, {
    relative = "editor",
    width = width,
    height = height,
    col = col,
    row = row,
    style = "minimal",
    zindex = 51,
  }, border, " Translate → " .. target .. " ", warn)

  bind_keys(state.input_buf)

  -- Cleared through lib rather than nvim_create_augroup: `group(name, true)`
  -- drops the previous window's records along with its autocmds, so re-opening
  -- the translate window replaces its two rows in the generated bindings table
  -- instead of adding another pair.
  local autocmd = require("lib.nvim.bindings.autocmd")
  local group = autocmd.group("language_translate_window", true)
  autocmd.create({ "TextChanged", "TextChangedI" }, on_change, {
    group = group,
    buffer = state.input_buf,
    desc = "[language] live translate on input change",
  })
  autocmd.create("WinClosed", function(ev)
    if tonumber(ev.match) == state.input_win then
      M.close()
    end
  end, {
    group = group,
    desc = "[language] close translate window",
  })

  if source_lines and #source_lines > 0 then
    M.refresh()
  end
  vim.cmd("startinsert")
end

---Open the interactive translation window.
---@param opts { target?: string, source_lines?: string[] }|nil
---@return nil
function M.open(opts)
  opts = opts or {}
  local target = opts.target or cfg().default_target
  if type(target) == "string" and target ~= "" then
    launch(target, opts.source_lines)
    return
  end
  require("ui.kit").select({
    items = cfg().default_langs or { "EN", "DE" },
    title = "Translate to…",
    on_select = function(item)
      if type(item) == "string" and item ~= "" then
        launch(item, opts.source_lines)
      end
    end,
  })
end

return M
