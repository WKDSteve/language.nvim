---@module 'language.hover'
---@brief The word under the cursor, translated, inside a hover.nvim float.
---@description
--- Reading English documentation and wanting one word in your own language is
--- the smallest possible translation, and it was the one shape this plugin
--- could not do: `:Translate` takes a *scope* -- a buffer, a selection, a
--- directory -- and a single word is none of those. The scope word `cword`
--- (see `language.scope`) fixed that half; this module is the other half, and
--- the difference is who asks. `:Translate DE cword` is you naming a language;
--- this is `:Hover show` over a word, with the language coming from the
--- configuration.
---
--- This registers a **position** preview with
--- [hover.nvim](https://github.com/WKDSteve/hover.nvim), and it is
--- `on_request` -- asked only for `:Hover show` or a key bound to it, never on
--- the automatic trigger.
---
--- **That flag is the whole reason this integration is allowed to exist.**
--- Every answer here is a request from this machine to a translation endpoint,
--- carrying the word the cursor is on. On the automatic trigger -- which fires
--- after every keystroke followed by quiet -- that would turn reading a
--- document into a stream of disclosures about what is being read, one word at
--- a time. It is the same class of thing hover.nvim's own `links.fetch` is off
--- by default for, and the same answer: only when asked, in as many words.
---
--- **It answers later where hover.nvim can take a late answer**, and blocks
--- where it cannot. A hover.nvim that hands the contribution `on_result` gets a
--- pending answer at once: the editor stays usable and the request is ended
--- when nobody waits for it any more. An older hover.nvim asks synchronously,
--- so there the translation is waited for. Both ways end after
--- `HOVER_TIMEOUT_MS`. Measured against the keyless Google endpoint on
--- 2026-09-03, one word, five words times two runs:
---
---     hover           929 ms / 452 ms
---     threshold       514 ms / 663 ms
---     ambiguous       448 ms / 465 ms
---     deliberately    590 ms / 452 ms
---     measurement     676 ms / 582 ms
---
--- 448-929 ms, which is the same order as sandbox.nvim's container lookups
--- (286-754 ms): bearable as a block only because nobody arrives here by
--- accident, and better not spent blocking at all. The wait is capped well
--- below `translate.timeout_ms`: that budget is for a command, and this one is
--- for a reader looking at a float.
---
--- **What that measurement also found, and it is the more important half:**
--- every one of those requests came back **HTTP 429** with Google's "your
--- computer or network may be sending automated queries" page, with and
--- without a browser user agent, while `api.datamuse.com` answered 200 from
--- the same machine at the same minute. So the numbers above are the cost of
--- the round trip, not proof that the answer arrives. The keyless endpoint is
--- an endpoint nobody promised, and this module reports what came back rather
--- than pretending it parsed -- see `explain_failure`.
---
---@see language.scope
---@see language.translate.providers.registry

require("language.@types")
-- The translate config shape lives with its own domain; without this the
-- `LanguageTranslateCfg` annotations below are names nothing defines.
require("language.translate.@types")

local M = {}

--- How long a hover waits for a translation, in either mode.
---
--- Deliberately not `translate.timeout_ms` (8 s by default). That budget
--- belongs to `:Translate`; this one is for a float somebody is waiting on, and
--- for an older hover.nvim it is time the editor cannot redraw. Measured worst
--- case above is 929 ms, so this is roughly twice the slowest observed answer.
--- hover.nvim has no timeout of its own for a late answer.
---@type integer
M.HOVER_TIMEOUT_MS = 2000

---@type boolean
local _registered = false

---@internal
---@return LanguageTranslateCfg
local function translate_cfg()
  local ok, config = pcall(require, "language.config")
  if not ok then
    return {}
  end
  local c = config.get()
  return (type(c) == "table" and type(c.translate) == "table") and c.translate or {}
end

--- The language this hover translates into.
---
--- `translate.default_target` when it is set, and English otherwise. The
--- fallback is here rather than in `DEFAULTS` because `nil` already means
--- something there: "ask", which is what the operator and visual maps do when
--- no target is fixed. A hover has nowhere to ask from -- it is handed a
--- cursor position and must return content -- so it needs an answer rather
--- than a question, and English is the one a reader of an unfamiliar language
--- most often wants. Setting `default_target` moves both.
---@return string
function M.target()
  local t = translate_cfg().default_target
  if type(t) == "string" and t ~= "" then
    return t
  end
  return "EN"
end

---@internal
--- Turn a provider failure into something a reader can act on.
---
--- The keyless Google endpoint answers an over-quota request with an HTML
--- page, and `vim.json.decode` on an HTML page says only "invalid translation
--- response" -- true, useless, and indistinguishable from a genuine parse bug.
--- Measured 2026-09-03: that is exactly what a 429 looks like from inside this
--- plugin. Naming the shape of what came back is the difference between "the
--- feature is broken" and "the endpoint is rate-limiting you".
---@param err any Whatever the provider passed as its failure value.
---@return string
local function explain_failure(err)
  local text = tostring(err)
  if text:lower():find("<html", 1, true) or text:find("invalid translation response", 1, true) then
    return "the endpoint answered with a page, not a translation (rate limit or block)"
  end
  return text
end

---@internal
--- Start the configured provider for one word. `done` gets the translation or
--- the reason there is none; it may run before this returns, and from any
--- context.
---@param word string
---@param target string
---@param done fun(lines: string[]|nil, err: string|nil)
---@return Language.Job|nil job
local function request(word, target, done)
  local ok_registry, registry = pcall(require, "language.translate.providers.registry")
  if not ok_registry then
    done(nil, "translate providers unavailable")
    return nil
  end

  local c = translate_cfg()
  local provider, resolve_err = registry.resolve(c)
  if not provider then
    done(nil, resolve_err or "no translate engine available")
    return nil
  end

  local ok_call, job = pcall(provider.translate, { word }, target, nil, c, function(ok, result)
    if not ok then
      done(nil, explain_failure(result))
    elseif type(result) ~= "table" or #result == 0 then
      done(nil, "the endpoint answered with nothing")
    else
      done(result, nil)
    end
  end)
  if not ok_call then
    done(nil, tostring(job))
    return nil
  end
  return job
end

---@internal
---@param job Language.Job|nil
local function cancel_job(job)
  if type(job) == "table" and type(job.cancel) == "function" then
    pcall(job.cancel)
  end
end

---@internal
---@return string
local function no_answer_in_time()
  return ("no answer within %d ms"):format(M.HOVER_TIMEOUT_MS)
end

---@internal
---@param word string
---@param target string
---@param lines string[]
---@return table content
local function answer_content(word, target, lines)
  return { lines = lines, title = ("%s -> %s"):format(word, target) }
end

---@internal
--- The old way, for a hover.nvim that cannot take a late answer: wait, and put
--- a failure into the float.
---
--- `vim.wait` with a predicate rather than a busy loop: it processes events, so
--- the job's exit callback runs while this waits. A timeout cancels the job --
--- leaving it running would land its answer in a float that has since been
--- dismissed, or in the next one.
---@param word string
---@param target string
---@return table content
local function answer_blocking(word, target)
  local done, lines, err = false, nil, nil
  local job = request(word, target, function(l, e)
    done, lines, err = true, l, e
  end)

  vim.wait(M.HOVER_TIMEOUT_MS, function()
    return done
  end, 20)

  if not done then
    cancel_job(job)
    -- The provider may call back from inside its cancel: the timeout wins.
    lines, err = nil, no_answer_in_time()
  end

  if not lines then
    return {
      lines = { ("%s: %s"):format(word, err or "translation failed") },
      title = ("translate -> %s"):format(target),
      highlight = "HoverError",
    }
  end
  return answer_content(word, target, lines)
end

---@internal
--- Whether the reader is still where the question was asked: the same current
--- window, buffer and cursor. A question about a place the cursor is not on
--- comes from the mouse pointer (a step in a hover the pointer opened), so
--- there the pointer must not have moved either.
---
--- hover.nvim drops a late answer whose place was left, but does not call
--- `cancel` at once while nothing is on screen: a warning has to check itself.
---@param bufnr integer
---@param row integer 1-based
---@param col integer 0-based
---@return fun(): boolean unchanged
local function watch_place(bufnr, row, col)
  local win = vim.api.nvim_get_current_win()
  local buf = vim.api.nvim_win_get_buf(win)
  local cursor = vim.api.nvim_win_get_cursor(win)
  local mouse = nil
  if not (buf == bufnr and cursor[1] == row and cursor[2] == col) then
    mouse = vim.fn.getmousepos()
  end
  return function()
    if
      vim.api.nvim_get_current_win() ~= win
      or vim.api.nvim_win_get_buf(win) ~= buf
      or not vim.deep_equal(vim.api.nvim_win_get_cursor(win), cursor)
    then
      return false
    end
    if not mouse then
      return true
    end
    local now = vim.fn.getmousepos()
    return now.screenrow == mouse.screenrow and now.screencol == mouse.screencol
  end
end

---@internal
--- A failure of the late way. The contribution declines, so the float has no
--- place for the reason: it is notified, or nobody would learn that the
--- endpoint refused. Not once the reader has moved on.
---@param word string
---@param err string|nil
---@param unchanged fun(): boolean see `watch_place`
local function report_failure(word, err, unchanged)
  local message = ("%s: %s"):format(word, err or "translation failed")
  vim.schedule(function()
    if unchanged() then
      require("lib.nvim.notify").create("[language.hover]").warn(message)
    end
  end)
end

---@internal
--- Answer through `on_result`: exactly once, unless hover.nvim called `cancel`
--- first. An answer that is there before this returns is returned directly.
---@param word string
---@param target string
---@param unchanged fun(): boolean see `watch_place`
---@param on_result fun(content: table|nil)
---@return table|nil content
local function answer_later(word, target, unchanged, on_result)
  local settled, returned = false, false
  local content ---@type table|nil
  local job ---@type Language.Job|nil
  local timer ---@type uv.uv_timer_t|nil

  local function stop_timer()
    if timer and not timer:is_closing() then
      timer:stop()
      timer:close()
    end
    timer = nil
  end

  --- Close the question, if it is still open.
  ---@return boolean closed `false` when it was closed before
  local function close()
    if settled then
      return false
    end
    settled = true
    stop_timer()
    return true
  end

  ---@param lines string[]|nil
  ---@param err string|nil
  local function deliver(lines, err)
    if lines then
      content = answer_content(word, target, lines)
    else
      report_failure(word, err, unchanged)
    end
    if returned then
      on_result(content)
    end
  end

  ---@param lines string[]|nil
  ---@param err string|nil
  local function settle(lines, err)
    if close() then
      deliver(lines, err)
    end
  end

  job = request(word, target, settle)
  returned = true
  if settled then
    return content
  end

  timer = vim.uv.new_timer()
  if timer then
    vim.uv.update_time() -- the loop clock is stale after synchronous work
    timer:start(
      M.HOVER_TIMEOUT_MS,
      0,
      vim.schedule_wrap(function()
        -- Closed before the cancel: a provider may call back from inside
        -- it, and the timeout is the reason to report.
        if close() then
          cancel_job(job)
          deliver(nil, no_answer_in_time())
        end
      end)
    )
  end

  return {
    pending = true,
    title = ("translate -> %s"):format(target),
    lines = { ("%s: translating ..."):format(word) },
    cancel = function()
      if close() then
        cancel_job(job)
      end
    end,
  }
end

--- The position preview hover.nvim asks for.
---
--- Declines -- returns `nil` -- rather than answering with an error whenever
--- there is nothing to translate: no word under the cursor. Declining is not
--- the same as failing, and hover.nvim treats it differently: a declined
--- contribution is not a page the reader has to step past with `<M-n>`.
---
--- With `on_result` (hover.nvim with late answers) the result is a pending
--- table and the translation arrives through `on_result`; a failure or a
--- timeout declines there and is notified while the reader is still at the
--- place asked about. Without it the call blocks, and a
--- failure *after* a word was found is answered in the float, because by then
--- the reader asked a question and silence would read as "hover.nvim is
--- broken".
---@param bufnr integer
---@param row integer 1-based
---@param col integer 0-based
---@param on_result? fun(content: table|nil) passed by a hover.nvim that takes a late answer
---@return { lines: string[], title?: string, highlight?: string, pending?: boolean, cancel?: fun() }|nil content hover.nvim's `Hover.Content`, written out rather than referenced: hover.nvim is an optional dependency and its types are not on this workspace's path.
function M.position(bufnr, row, col, on_result)
  local word = require("language.scope").cword_at(bufnr, row, col)
  if not word then
    return nil
  end

  local target = M.target()
  if type(on_result) == "function" then
    return answer_later(word, target, watch_place(bufnr, row, col), on_result)
  end
  return answer_blocking(word, target)
end

--- Whether the contribution is registered with hover.nvim right now.
---
--- For `:checkhealth language`, and for the one question anyone asks after
--- wiring a contribution up: did mine arrive. Read back out of hover.nvim's
--- own registry rather than from a flag this module sets, so a hover.nvim that
--- dropped the registration reports.
---@return boolean
function M.registered()
  local ok, registry = pcall(require, "hover.registry")
  if not ok or type(registry.contributors) ~= "function" then
    return _registered
  end
  for _, c in ipairs(registry.contributors() or {}) do
    if c.name == "language.nvim" and (c.positions or 0) > 0 then
      return true
    end
  end
  return false
end

--- Register with hover.nvim, if it is installed and the switch is on.
---
--- Soft in both directions and silent about it: no hover.nvim is not a
--- failure, it is a machine without the optional half. `:checkhealth language`
--- is where the four possible states are told apart.
---@return boolean registered
function M.setup()
  local config_ok, config = pcall(require, "language.config")
  if config_ok and config.get().hover == false then
    _registered = false
    return false
  end

  local ok, registry = pcall(require, "hover.registry")
  if not ok or type(registry.register) ~= "function" then
    _registered = false
    return false
  end

  registry.register("language.nvim", {
    -- `on_request` is not decoration here: without it every quiet moment over
    -- a word becomes a request to a translation endpoint. An older hover.nvim
    -- that ignores the flag would do exactly that, which is why health reports
    -- the flag rather than assuming it.
    positions = { { fn = M.position, on_request = true } },
  })
  _registered = true
  return true
end

return M
