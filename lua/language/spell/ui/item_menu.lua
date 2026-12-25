---@module 'language.spell.ui.item_menu'
---@brief Cursor-anchored action menu for a single spell issue (ui.kit).
---@description
--- Presents the per-issue actions (choose suggestion, replace all, add to
--- dictionary, ignore, jump). Each action mutates via language.spell.core.actions
--- / ignore and then calls `on_done` so the caller can re-scan and re-open the
--- review panel.

local api = vim.api

local kit = require("ui.kit")
local notify = require("lib.nvim.notify").create("[language.spell]")
local actions = require("language.spell.core.actions")
local ignore = require("language.spell.core.ignore")
local native = require("language.spell.providers.native")

local M = {}

---@internal
---Pick a suggestion for `issue`, then run `apply(chosen, issue)`, the issue at its position by then.
---@param issue LanguageSpellIssue
---@param title string
---@param apply fun(word: string, issue: LanguageSpellIssue)
---@return nil
local function pick_suggestion(issue, title, apply)
  local suggestions = issue.suggestions or native.suggest(issue)
  if #suggestions == 0 then
    notify.info(("No suggestions for '%s'"):format(issue.word))
    return
  end
  local release = actions.hold(issue)
  kit.select({
    items = suggestions,
    title = title,
    on_select = function(item)
      local now = release()
      if type(item) == "string" and item ~= "" then
        apply(item, now)
      end
    end,
    on_cancel = release,
  })
end

---@internal
---Replace every whole word like the issue's in its buffer. A word that stands nowhere on its own (a subword of
---`getUserNmae`, which is what a split identifier reports) is replaced where the issue is.
---@param issue LanguageSpellIssue
---@param word string
---@return boolean ok, integer|string count_or_err
local function replace_all(issue, word)
  local ok, count = actions.replace_all_in_buffer(issue.bufnr, issue.word, word)
  if ok and count == 0 then
    local done, err = actions.replace_at(issue, word)
    return done, done and 1 or err or "not replaced"
  end
  return ok, count
end

---The window a jump goes to, and what it shows. The menus stay open while another window is entered, and the buffer of
---that one is not to be replaced.
---@class LanguageSpellAsked
---@field win integer
---@field buf integer

---@return LanguageSpellAsked
function M.asked_here()
  return { win = api.nvim_get_current_win(), buf = api.nvim_get_current_buf() }
end

---Jump to an issue's location, in the window it was asked for in. Public so the review panel
---(`spell/ui/panel.lua`) can offer the same jump as a direct key, without
---going through the action menu. Nothing happens, and it is said, when that window is closed or shows another buffer,
---or when the word or its buffer is gone.
---@param issue LanguageSpellIssue
---@param asked? LanguageSpellAsked  # default: the current window
---@return boolean jumped
function M.jump_to(issue, asked)
  asked = asked or M.asked_here()
  if issue.lost or (issue.bufnr and not api.nvim_buf_is_loaded(issue.bufnr)) then
    notify.warn(("'%s' is gone or was changed; not jumped to"):format(issue.word))
    return false
  end
  local shown = api.nvim_win_is_valid(asked.win) and api.nvim_win_get_buf(asked.win)
  if not shown or (shown ~= asked.buf and shown ~= issue.bufnr) then
    notify.warn(
      ("Not jumped to '%s': its window is closed or shows another buffer"):format(issue.word)
    )
    return false
  end
  api.nvim_set_current_win(asked.win)
  if issue.bufnr then
    api.nvim_set_current_buf(issue.bufnr)
  elseif issue.path and issue.path ~= "" then
    require("lib.nvim.buffer.open_literal")(issue.path)
  end
  pcall(api.nvim_win_set_cursor, 0, { issue.lnum, math.max(0, issue.col - 1) })
  return true
end

---@internal
---Is this a grammar/style issue (fixed via LSP code actions, not spellsuggest)?
---@param issue LanguageSpellIssue
---@return boolean
local function is_grammar(issue)
  return issue.kind == "grammar"
    or issue.kind == "style"
    or issue.source == "harper"
    or issue.source == "ltex"
end

---@internal
---How long to wait after an LSP code action before re-reading the buffer.
---@return integer
local function lsp_refresh_delay_ms()
  local ok, config = pcall(require, "language.config")
  if not ok or type(config.get) ~= "function" then
    return 500
  end
  local cfg = config.get() or {}
  local n = ((cfg.spell or {}).ui or {}).lsp_refresh_delay_ms
  return (type(n) == "number" and n >= 0) and n or 500
end

---@internal
---Apply an LSP code action at the issue location. Delegates to Neovim's own
---code_action (which handles resolve/apply/offset-encoding and the picker), then
---schedules `on_done` so the panel refreshes after a fix is applied.
---@param issue LanguageSpellIssue
---@param on_done fun()
---@param asked LanguageSpellAsked
---@return nil
local function apply_lsp_fix(issue, on_done, asked)
  if not M.jump_to(issue, asked) then
    return
  end
  local ok = pcall(vim.lsp.buf.code_action)
  if not ok then
    notify.warn("No LSP client provides code actions here")
    return
  end
  -- The action is applied asynchronously by the user's pick, so the refresh
  -- can only wait a plausible while and look again -- there is no completion
  -- signal to hook. Half a second is a guess at *someone else's* latency,
  -- which is exactly the kind of number that is wrong on a slow server and
  -- wasteful on a fast one, so `spell.ui.lsp_refresh_delay_ms` owns it.
  vim.defer_fn(on_done, lsp_refresh_delay_ms())
end

---Build the action list for `issue`. Grammar/style issues (harper/ltex) are
---fixed via LSP code actions; spelling issues use suggestion replacement.
---Public for testing, and reused by `spell/ui/panel.lua` to drive its own
---direct keymaps (`id` is the stable lookup key for that; `label` is only
---for display).
---@param issue LanguageSpellIssue
---@param on_done fun()
---@param asked? LanguageSpellAsked  # the window for a jump, default: the current one
---@return { id: string, label: string, action: fun() }[]
function M._items(issue, on_done, asked)
  asked = asked or M.asked_here()
  local function done_msg(ok, err, ok_msg)
    if ok then
      notify.info(ok_msg)
      on_done()
    else
      notify.error(tostring(err))
    end
  end

  local ignore_items = {
    {
      id = "ignore_session",
      label = "Ignore (session)",
      action = function()
        ignore.add_session(issue.word)
        notify.info(("Ignoring '%s' this session"):format(issue.word))
        on_done()
      end,
    },
    {
      id = "ignore_persistent",
      label = "Ignore (persistent)",
      action = function()
        local ok, err = ignore.add_persistent(issue.word)
        done_msg(ok, err, ("Ignoring '%s' permanently"):format(issue.word))
      end,
    },
    {
      id = "jump",
      label = "Jump to location",
      action = function()
        M.jump_to(issue, asked)
      end,
    },
  }

  ---@type { id: string, label: string, action: fun() }[]
  local items

  if is_grammar(issue) then
    items = {
      {
        id = "lsp_fix",
        label = "Apply LSP fix…",
        action = function()
          apply_lsp_fix(issue, on_done, asked)
        end,
      },
    }
  else
    items = {
      {
        id = "suggest",
        label = "Choose suggestion…",
        action = function()
          -- With dictionary.replace_all, a chosen suggestion is applied to every
          -- occurrence of the word in the buffer (spellrepall-style); otherwise
          -- only the exact occurrence under the issue is replaced.
          local everywhere = require("language.config").get().spell.dictionary.replace_all
          pick_suggestion(issue, "Replace '" .. issue.word .. "'", function(word, now)
            if everywhere and issue.bufnr then
              local ok, count = replace_all(now, word)
              if ok then
                notify.info(("Replaced %d occurrence(s) with '%s'"):format(count, word))
                on_done()
              else
                notify.error(tostring(count))
              end
            else
              local ok, err = actions.replace_at(now, word)
              if ok then
                notify.info(("Replaced with '%s'"):format(word))
                on_done()
              else
                notify.error(tostring(err))
              end
            end
          end)
        end,
      },
      {
        id = "replace_all",
        label = "Replace all in buffer…",
        action = function()
          pick_suggestion(issue, "Replace all '" .. issue.word .. "'", function(word, now)
            local ok, count = replace_all(now, word)
            if ok then
              notify.info(("Replaced %d occurrence(s) with '%s'"):format(count, word))
              on_done()
            else
              notify.error(tostring(count))
            end
          end)
        end,
      },
      {
        id = "add_dict",
        label = "Add to dictionary",
        action = function()
          local ok, err = actions.add_to_dict(issue.word)
          done_msg(ok, err, ("Added '%s' to dictionary"):format(issue.word))
        end,
      },
    }
  end

  vim.list_extend(items, ignore_items)
  return items
end

---Open the action menu for `issue`. `on_done` runs after any mutating action.
---@param issue LanguageSpellIssue
---@param on_done fun()|nil
---@param asked? LanguageSpellAsked  # the window for a jump, default: the current one
---@return nil
function M.open(issue, on_done, asked)
  asked = asked or M.asked_here()
  on_done = on_done or function() end
  local title = is_grammar(issue) and (issue.message or issue.word) or issue.word
  local items = M._items(issue, on_done, asked)
  -- The menu, too, is open as long as it is: the action runs for the issue where it stands by then. (The menu does not
  -- say when it is dismissed; what is held then stays in the buffer as invisible marks.)
  local release = actions.hold(issue)
  for i, item in ipairs(items) do
    item.action = function()
      M._items(release(), on_done, asked)[i].action()
    end
  end
  kit.menu({ title = title, items = items })
end

return M
