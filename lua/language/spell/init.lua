---@module 'language.spell'
---@brief Spell/grammar domain entry point: sessions, scope orchestration, output.
---@description
--- The single place both entry points (`:Spellcheck` and the Lua facade) go
--- through: it normalizes the scope, applies the language, and routes to the
--- right UI (the review panel by default, or the quickfix/Trouble list).
---
--- Buffer-scope runs a toggleable *session* (spell/spelllang saved & restored,
--- per-buffer fix keymaps). Wider scopes (cwd/path) produce a one-shot overview.

require("language.@types")
require("language.spell.@types")

local api = vim.api
local bufopt = require("language.util.bufopt")

local notify = require("lib.nvim.notify").create("[language.spell]")
local native = require("language.spell.providers.native")
local collect = require("language.spell.core.collect")
local list = require("language.spell.ui.list")

local M = {}

local SOURCE = "language.spell"

---Per-buffer session state.
---@type table<integer, LanguageSpellBufState>
local sessions = {}

---Buffers currently carrying our diagnostics (for cleanup).
---@type table<integer, true>
local touched = {}

-- ── Helpers ─────────────────────────────────────────────────────────────────

---@internal
---@return LanguageSpellCfg
local function cfg()
  return require("language.config").get().spell
end

---@internal
---@param bufnr integer
---@return boolean
local function buf_valid(bufnr)
  return type(bufnr) == "number" and api.nvim_buf_is_valid(bufnr)
end

---@internal
---@return boolean
local function view_is_panel()
  local ui = cfg().ui
  return ui and ui.view == "picker"
end

---@internal
---The window showing `bufnr`: the current one when it does, else the first
---one `bufwinid` finds, else nil.
---
---Never "just the current window": `list.open()` leaves the quickfix / Trouble
---window current, so options set or restored there would land on the list
---instead of on the checked buffer.
---@param bufnr integer
---@param hint? integer window remembered from an earlier call
---@return integer|nil
local function buf_win(bufnr, hint)
  if hint and api.nvim_win_is_valid(hint) and api.nvim_win_get_buf(hint) == bufnr then
    return hint
  end
  local cur = api.nvim_get_current_win()
  if api.nvim_win_get_buf(cur) == bufnr then
    return cur
  end
  local win = vim.fn.bufwinid(bufnr)
  return win ~= -1 and win or nil
end

---@internal
---Window-local 'spell' of `win` (false without a window).
---@param win integer|nil
---@return boolean
local function get_spell(win)
  if not win then
    return false
  end
  return api.nvim_get_option_value("spell", { win = win }) == true
end

---@internal
---Set the window-LOCAL 'spell' of `win`, leaving the global value alone
---(`vim.wo.spell = x` behaves like `:set` and changes both).
---@param win integer|nil
---@param on boolean
---@return nil
local function set_spell(win, on)
  if win and api.nvim_win_is_valid(win) then
    api.nvim_set_option_value("spell", on, { scope = "local", win = win })
  end
end

---@internal
---Temporarily set 'spelllang' of `bufnr` (buffer-local), returning the prior.
---@param bufnr integer
---@param lang string
---@return string prev
local function apply_lang(bufnr, lang)
  local prev = bufopt.get(bufnr, "spelllang")
  if type(prev) ~= "string" or prev == "" then
    prev = "en"
  end
  vim.bo[bufnr].spelllang = lang
  return prev
end

---@internal
---Remember the buffers a publish went to, next to those of the sessions in other buffers.
---@param bufs table<integer, true>
---@return nil
local function touch(bufs)
  for bufnr in pairs(bufs) do
    touched[bufnr] = true
  end
end

-- ── Fix keymaps (buffer-local, session scope) ───────────────────────────────

---@internal
---What was bound in which buffer, so detaching deletes exactly those keys.
---
---Reading the config again at detach time was almost right and wrong in the
---one case that matters: a user who changes `spell.keymaps` while a session
---is open would have the old keys left behind forever.
---@type table<integer, Lib.Keymap.Registered[]>
local session_bound = {}

---@internal
---The session keys, declared as named actions.
---
---They live in the same `spell.keymaps` table as `panel`, but are bound
---buffer-locally and only while a session is running -- so they are declared
---here, beside the code that binds them, and `panel` is declared in
---`language.bindings.keymaps` beside the code that binds that.
---@param bufnr integer
---@return nil
local function attach_keymaps(bufnr)
  local master = require("language.config").get().keymaps
  if master and master.enable == false then
    return
  end
  local km = cfg().keymaps or {}

  ---@type table<string, Lib.Keymap.Action>
  local actions = {
    fix = {
      desc = "Correct word & advance",
      opts = { silent = true },
      rhs = function()
        M.fix_current()
      end,
    },
    fix1 = {
      desc = "Accept first suggestion & advance",
      opts = { silent = true },
      rhs = function()
        local target_bufnr = bufnr
        vim.cmd("normal! 1z=")
        vim.defer_fn(function()
          if not buf_valid(target_bufnr) then
            return
          end
          M.refresh(target_bufnr)
          M.goto_next()
        end, 60)
      end,
    },
    next = {
      desc = "Next spell error",
      opts = { silent = true },
      rhs = function()
        M.goto_next(vim.v.count1)
      end,
    },
  }

  ---@type table<string, string|string[]|false>
  local user = {}
  for _, name in ipairs({ "fix", "fix1", "next" }) do
    if km[name] ~= nil then
      user[name] = km[name]
    end
  end

  session_bound[bufnr] = require("lib.nvim.bindings.keymap").register(
    "language",
    { order = { "fix", "fix1", "next" }, actions = actions },
    user,
    { buffer = bufnr, surface = "spell/session" }
  )
end

---@internal
---@param bufnr integer
---@return nil
local function detach_keymaps(bufnr)
  local bound = session_bound[bufnr]
  session_bound[bufnr] = nil
  if not bound or not buf_valid(bufnr) then
    return
  end
  for _, e in ipairs(bound) do
    if e.bound and e.lhs then
      pcall(vim.keymap.del, e.mode, e.lhs, { buffer = bufnr })
    end
  end
end

-- ── Public API ──────────────────────────────────────────────────────────────

---@internal
---Jump `count` diagnostics forward (negative = backward) in our namespace.
---@param count integer
---@return nil
local function diag_jump(count)
  local ok = pcall(function()
    -- `float` is deprecated since 0.12, where `on_jump` takes its place: an empty one keeps the
    -- user's own from `vim.diagnostic.config({ jump = ... })` from running, as `float = false` does
    -- on 0.11.
    vim.diagnostic.jump({
      count = count,
      float = false,
      on_jump = function() end,
      namespace = list.ns,
    })
  end)
  if not ok then
    -- Older API fallback: no built-in magnitude support, so step one
    -- diagnostic at a time, `count` times, in the requested direction.
    ---@diagnostic disable-next-line: deprecated
    local step = count > 0 and vim.diagnostic.goto_next or vim.diagnostic.goto_prev
    for _ = 1, math.abs(count) do
      pcall(step, { namespace = list.ns, float = false })
    end
  end
end

---Jump to the next spell diagnostic in our namespace.
---@param count? integer number of diagnostics to skip forward (default 1)
---@return nil
function M.goto_next(count)
  diag_jump(count or 1)
end

---Jump to the previous spell diagnostic in our namespace.
---@param count? integer number of diagnostics to skip backward (default 1)
---@return nil
function M.goto_prev(count)
  diag_jump(-(count or 1))
end

---Open the z= suggestion menu for the word under cursor, then refresh & advance.
---@return nil
function M.fix_current()
  local bufnr = api.nvim_get_current_buf()
  -- Not `:normal! z=`: that ends where its keys end, so the menu would be cancelled before a number can be typed.
  -- "i": in front of keys typed ahead, which are the answer.
  api.nvim_feedkeys("z=", "ni", false)
  local function advance()
    if not buf_valid(bufnr) or not sessions[bufnr] then
      return
    end
    -- The menu is still open: moving the cursor now would move it under the replacement.
    local mode = api.nvim_get_mode()
    if mode.blocking or mode.mode ~= "n" then
      vim.defer_fn(advance, 60)
      return
    end
    if api.nvim_get_current_buf() ~= bufnr then
      return
    end
    M.refresh(bufnr)
    M.goto_next()
  end
  vim.defer_fn(advance, 60)
end

---@type fun(bufnr: integer)
local end_session

---@internal
---Keep the line range of a selection session on its lines while the text is edited. Not an extmark: a replacement
---of whole lines, as "Replace all in buffer" does it, moves both of its ends to the first line.
---@param bufnr integer
---@param st LanguageSpellBufState
---@return nil
local function follow_range(bufnr, st)
  api.nvim_buf_attach(bufnr, false, {
    on_lines = function(_, _, _, first, last, new_last)
      if sessions[bufnr] ~= st then
        return true -- the session is over: detach
      end
      local range, delta = st.range, new_last - last
      local s = range.s - 1 -- 0-based as `first`; `range.e` is then exclusive
      local emptied = s == range.e and first == s
      if last <= s and not emptied then
        range.s, range.e = range.s + delta, range.e + delta
      elseif first < range.e or emptied then
        s = math.min(s, math.max(first, new_last))
        range.s, range.e = s + 1, math.max(s, range.e + delta)
      end
    end,
    on_reload = function() end, -- without it `:edit` ends the attachment
  })
end

---Re-scan the given (or current) buffer session and update diagnostics + list.
---@param bufnr? integer
---@return nil
function M.refresh(bufnr)
  bufnr = bufnr or api.nvim_get_current_buf()
  if not buf_valid(bufnr) or not sessions[bufnr] then
    return
  end

  local range = sessions[bufnr].range
  local scope = range
      and { kind = "selection", bufnr = bufnr, range = { s = range.s, e = range.e } }
    or { kind = "buffer", bufnr = bufnr }
  ---@cast scope LanguageScope
  local issues = collect.scan(scope, cfg())

  list.clear({ [bufnr] = true })
  touch(list.publish(issues, SOURCE, cfg().max_highlights, cfg().highlights))

  local use_trouble = cfg().ui and cfg().ui.view ~= "quickfix"
  list.refresh(issues, { use_trouble = use_trouble, source = SOURCE, title = "Spellcheck" })

  if #issues == 0 then
    notify.info("No spelling errors remaining — session closed")
    end_session(bufnr)
  end
end

---@internal
---Whether `scope` is one this domain cannot act on, having said so.
---
--- `cword` is a translate scope. It lives in the *shared* scope word set so
--- that `:Translate DE cword` cannot read `cword` as a second language code --
--- and the price of sharing it is this refusal. Without it a `:Spellcheck
--- cword` falls through to the buffer branch and checks the whole buffer,
--- which is a wrong answer wearing the shape of a right one.
---
--- Called from both entry points that normalize a scope. Written once because
--- it was very nearly written in only one of them.
---@param scope LanguageScope
---@return boolean rejected
local function rejects(scope)
  if scope.kind == "cword" then
    notify.warn("`cword` is a :Translate scope -- :Spellcheck takes a buffer, a range or a path")
    return true
  end
  -- From `spell.default_scope = "path"`, or the bare word: a path scope that names nothing.
  if scope.kind == "path" and (scope.path or "") == "" then
    notify.warn(
      'the scope "path" needs a file or folder: :Spellcheck path=<p> (spell.default_scope = "path" names none)'
    )
    return true
  end
  return false
end

---The scope of a call that names none: `spell.default_scope`.
---@return LanguageScope
local function default_scope()
  return (require("language.scope").parse({}, { default_kind = cfg().default_scope }))
end

---A scope word from the Lua facade. A bare "path" names no file, like the command's: `parse` would read it as an
---unknown word and hand back the default scope.
---@param word string
---@return LanguageScope
local function word_scope(word)
  if word == "path" or word == "path=" then
    return { kind = "path" }
  end
  return (require("language.scope").parse({ word }))
end

---Run a spell check over `scope`. String scope kinds are also accepted for the
---Lua facade (`M.spellcheck`).
---@param lang? string
---@param scope? LanguageScope|string
---@return nil
function M.run(lang, scope)
  if not native.available() then
    notify.error("vim.spell.check requires Neovim >= 0.9")
    return
  end

  -- Normalize a string scope from the facade into a scope object.
  if type(scope) == "string" then
    if scope == "clear" then
      return M.clear()
    elseif scope == "refresh" then
      return M.refresh()
    end
    scope = word_scope(scope)
  end
  ---@cast scope LanguageScope|nil
  scope = scope or default_scope()
  if rejects(scope) then
    return
  end

  lang = (type(lang) == "string" and lang ~= "") and lang or nil

  -- Panel view (default): apply the language, then open the interactive review
  -- panel over the scope. This is the flagship "work through the list" UI.
  if view_is_panel() then
    if lang and scope.kind ~= "cwd" and scope.kind ~= "path" then
      local b = scope.bufnr or api.nvim_get_current_buf()
      if buf_valid(b) then
        vim.bo[b].spelllang = lang
        set_spell(buf_win(b), true)
      end
    end
    require("language.spell.ui.panel").open(scope, cfg())
    return
  end

  local use_trouble = cfg().ui and cfg().ui.view ~= "quickfix"
  local scope_label = require("language.scope").label(scope)

  -- Wide scopes: one-shot overview (no per-buffer session toggling). Collection
  -- is async-capable (external CLI provider for cwd/path), so publish/open the
  -- list in the callback.
  if scope.kind == "cwd" or scope.kind == "path" then
    collect.gather(scope, cfg(), function(issues)
      if #issues == 0 then
        notify.info(("No spelling errors found (%s)"):format(scope_label))
        return
      end
      touch(list.publish(issues, SOURCE, cfg().max_highlights, cfg().highlights))
      list.open(
        issues,
        { use_trouble = use_trouble, source = SOURCE, title = "Spellcheck: " .. scope_label }
      )
      notify.info(("%d spelling issue(s) across %s"):format(#issues, scope_label))
    end)
    return
  end

  -- Buffer/visible/selection: session semantics on the target buffer.
  local bufnr = scope.bufnr or api.nvim_get_current_buf()
  if not buf_valid(bufnr) then
    notify.warn("Current buffer is invalid")
    return
  end

  -- Toggle off an active session.
  if sessions[bufnr] then
    return M.clear()
  end

  local win = buf_win(bufnr)
  local spell_was_on = get_spell(win)
  local prev_spelllang = lang and apply_lang(bufnr, lang) or bufopt.get(bufnr, "spelllang")
  if not spell_was_on then
    set_spell(win, true)
  end

  local issues = collect.scan(scope, cfg())

  if #issues == 0 then
    notify.info("No spelling errors found")
    set_spell(win, spell_was_on)
    if lang then
      vim.bo[bufnr].spelllang = prev_spelllang
    end
    return
  end

  sessions[bufnr] = {
    spell_was_on = spell_was_on,
    prev_spelllang = prev_spelllang,
    lang = lang or bufopt.get(bufnr, "spelllang"),
    win = win,
  }
  if scope.kind == "selection" and scope.range then
    sessions[bufnr].range = { s = scope.range.s, e = scope.range.e }
    follow_range(bufnr, sessions[bufnr])
  end

  touch(list.publish(issues, SOURCE, cfg().max_highlights, cfg().highlights))
  attach_keymaps(bufnr)
  list.open(issues, { use_trouble = use_trouble, source = SOURCE, title = "Spellcheck" })
  notify.info(("%d spelling issue(s) found (%s)"):format(#issues, scope_label))
end

---@internal
---Which buffer `clear()` should act on.
---
---The current one, when it has a session. Otherwise the only active session,
---if there is exactly one: `list.open` leaves the cursor in the quickfix /
---Trouble window, so "toggle the session off" pressed from there used to
---resolve to that window's buffer, find no session, and leave the real one
---running with its keymaps still attached. With several sessions open there
---is no such single answer, and the current buffer stays the correct one.
---@return integer
local function resolve_session_buf()
  local cur = api.nvim_get_current_buf()
  if sessions[cur] then
    return cur
  end
  local only, count = nil, 0
  for bufnr in pairs(sessions) do
    only, count = bufnr, count + 1
  end
  return (count == 1 and buf_valid(only)) and only or cur
end

---Deactivate the session of `bufnr` and restore its options.
---@param bufnr integer
---@return nil
end_session = function(bufnr)
  local st = sessions[bufnr]

  -- A session in another buffer goes on, with its diagnostics.
  ---@type table<integer, true>
  local kept, dropped = {}, { [bufnr] = true }
  for b in pairs(touched) do
    if b ~= bufnr and sessions[b] then
      kept[b] = true
    else
      dropped[b] = true
    end
  end
  list.clear(dropped)
  touched = kept
  -- The panel view (default UI) publishes diagnostics/highlights outside
  -- this module's session tracking (it can span buffers never registered in
  -- `sessions`/`touched`), so it needs its own explicit cleanup here too.
  require("language.spell.ui.panel").clear()
  sessions[bufnr] = nil
  detach_keymaps(bufnr)

  -- Restore on the checked buffer and its window, not the current one: after
  -- `list.open()` that is the quickfix / Trouble window.
  if st and buf_valid(bufnr) then
    set_spell(buf_win(bufnr, st.win), st.spell_was_on)
    if type(st.prev_spelllang) == "string" and st.prev_spelllang ~= "" then
      vim.bo[bufnr].spelllang = st.prev_spelllang
    end
  end

  local use_trouble = cfg().ui and cfg().ui.view ~= "quickfix"
  list.close(use_trouble)
  notify.info("Spell checker deactivated")
end

---Deactivate the session for the current buffer and restore options.
---@return nil
function M.clear()
  end_session(resolve_session_buf())
end

---Open the interactive review panel over `scope` (default: current buffer).
---@param scope? LanguageScope|string
---@return nil
function M.open_panel(scope)
  if not native.available() then
    notify.error("vim.spell.check requires Neovim >= 0.9")
    return
  end
  if type(scope) == "string" then
    scope = word_scope(scope)
  end
  ---@cast scope LanguageScope|nil
  scope = scope or default_scope()
  if rejects(scope) then
    return
  end
  require("language.spell.ui.panel").open(scope, cfg())
end

---GC hook: drop per-buffer session state + cached scan for a deleted buffer.
---(Live-scan timers are owned and cleaned up by `language.spell.live`.)
---@param bufnr integer
---@return nil
function M.on_buf_delete(bufnr)
  sessions[bufnr] = nil
  require("language.spell.core.cache").invalidate(bufnr)
end

return M
