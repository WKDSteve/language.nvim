---@module 'language.spell.providers.cspell_server'
---@brief Persistent cspell sidecar client (fast, code-aware buffer checks).
---@description
--- Keeps a Node process (`node/cspell_server.js`) alive that has cspell-lib
--- loaded, so buffer spell-checks avoid the ~200-400 ms cspell/Node cold start
--- — fast enough for live scanning. Talks newline-delimited JSON over the job's
--- stdin/stdout, matching responses by id (supports cancellation + timeout).
--- Used for single-buffer scopes when "cspell_server" is in `providers.buffer`.
---
--- cspell-lib is ESM and resolves its bundled dictionaries relative to the
--- process cwd, so the sidecar is spawned with cwd inside the cspell install
--- (derived from `npm root -g`).
---
--- Without `spell.providers.trust_project_config` the configuration of the
--- checked file's project cannot run code; what is left out is said once.

require("language.@types")
require("language.spell.@types")

local project = require("language.spell.providers.project_config")
local putil = require("language.spell.providers.util")

local api = vim.api
local fn = vim.fn

local M = {}

M.name = "cspell"
M.supports = { buffer = true, cwd = false, grammar = false }

---@internal
---How long the sidecar may take to load cspell-lib until its ready line (ms); usually it is well below a second.
---@type integer
M.START_TIMEOUT_MS = 20000

---@internal
---Guard of one check (ms) for a config without `providers.cspell_server.timeout_ms`; DEFAULTS has the same.
---@type integer
local CHECK_TIMEOUT_MS = 6000

---@class Language.CspellServerState
local state = {
  jid = nil, ---@type integer|nil
  ready = false,
  failed = false,
  starting = false,
  resolving = false,
  resolved = false,
  warned = false,
  entry = nil, ---@type string|nil   cspell-lib dist/index.js
  cwd = nil, ---@type string|nil     node_modules dir containing cspell-lib
  next_id = 0,
  pending = {}, ---@type table<integer, fun(issues: LanguageSpellIssue[])>
  start_cbs = {}, ---@type fun(ok: boolean)[]
  start_timer = nil, ---@type table|nil  running while the ready line is awaited
  resolve_cbs = {}, ---@type fun(ok: boolean)[]
  stdout_buf = "",
}

---node + cspell must be present, and the sidecar must not have failed.
---@see LanguageSpellProvider
---@return boolean
function M.available()
  return require("language.util.installed")("node")
    and require("language.util.installed")("cspell")
    and not state.failed
end

---@internal
---Warn once per session that the sidecar is not contributing issues, so a
---dead/struggling sidecar does not spam a notification on every debounced
---re-scan while the user still learns their configured checker isn't running.
---@param msg string
---@return nil
local function warn_once(msg)
  if state.warned then
    return
  end
  state.warned = true
  require("lib.nvim.notify").create("[language.spell]").warn(msg)
end

-- ── Resolution: find cspell-lib's entry + a cwd where its dicts resolve ──────

---@internal
---Locate cspell-lib's entry point and a cwd from which its dictionaries resolve.
---@param cb fun(ok: boolean)
---@return nil
local function resolve(cb)
  if state.resolved then
    cb(true)
    return
  end
  state.resolve_cbs[#state.resolve_cbs + 1] = cb
  if state.resolving then
    return
  end
  state.resolving = true

  require("language.util.job").run({ "npm", "root", "-g" }, {
    timeout_ms = 8000,
    on_done = function(ok, out)
      local root = ok and vim.trim(out or "") or ""
      if root ~= "" then
        local candidates = {
          root .. "/cspell/node_modules/cspell-lib/dist/index.js", -- nested (npm global)
          root .. "/cspell-lib/dist/index.js", -- hoisted
        }
        for _, cand in ipairs(candidates) do
          if fn.filereadable(cand) == 1 then
            state.entry = cand
            state.cwd = fn.fnamemodify(cand, ":h:h:h") -- .../node_modules (holds cspell-lib + @cspell)
            state.resolved = true
            break
          end
        end
      end
      local cbs = state.resolve_cbs
      state.resolve_cbs = {}
      state.resolving = false
      for _, c in ipairs(cbs) do
        c(state.resolved)
      end
    end,
  })
end

-- ── Process lifecycle ───────────────────────────────────────────────────────

---@internal
---Fires and clears all pending "sidecar started" callbacks with `ok`.
---@param ok boolean
---@return nil
local function flush_start(ok)
  local cbs = state.start_cbs
  state.start_cbs = {}
  state.starting = false
  if state.start_timer then
    state.start_timer:stop()
    state.start_timer:close()
    state.start_timer = nil
  end
  for _, c in ipairs(cbs) do
    c(ok)
  end
end

---@internal
---Dispatch one complete JSON line from the sidecar.
---@param line string
---@return nil
local function handle_line(line)
  if line == "" then
    return
  end
  local ok, msg = pcall(vim.json.decode, line)
  if not ok or type(msg) ~= "table" then
    return
  end
  if msg.ready then
    if state.failed then
      return -- too late, it is being stopped
    end
    state.ready = true
    flush_start(true)
    return
  end
  if msg.error and not msg.id then
    state.failed = true
    require("lib.nvim.notify")
      .create("[language.spell]")
      .error("cspell server: " .. tostring(msg.error))
    flush_start(false)
    return
  end
  if msg.id then
    local pcb = state.pending[msg.id]
    state.pending[msg.id] = nil
    if type(msg.issues) ~= "table" then
      -- No issues and "the check failed" must not look the same.
      local why = type(msg.error) == "string" and msg.error or "an answer without issues"
      warn_once(
        ("cspell server: check failed (%s) -- showing results from other providers only"):format(
          why
        )
      )
    end
    if pcb then
      pcb(type(msg.issues) == "table" and msg.issues or {})
    end
  end
end

---@internal
---`jobstart` stdout handler: buffers partial output and dispatches whole lines.
---@param _ integer job id (unused)
---@param data string[]|nil
---@return nil
local function on_stdout(_, data)
  if not data then
    return
  end
  state.stdout_buf = state.stdout_buf .. table.concat(data, "\n")
  while true do
    local nl = state.stdout_buf:find("\n", 1, true)
    if not nl then
      break
    end
    local line = state.stdout_buf:sub(1, nl - 1)
    state.stdout_buf = state.stdout_buf:sub(nl + 1)
    handle_line(line)
  end
end

---@internal
---Derive the two-letter spell language from config or `'spelllang'`.
---@param cfg LanguageSpellCfg
---@return string
local function language(cfg)
  local sl = (cfg.providers and cfg.providers.native and cfg.providers.native.spelllang)
    or vim.o.spelllang
    or "en"
  return (tostring(sl):match("%a%a")) or "en"
end

---How long `stop_sidecar` waits for the killed process to be gone (ms).
local REAP_MS = 2000

---@internal
---Stop the sidecar. On Windows its process is killed by pid and awaited instead of `jobstop`: Neovim ends every
---process whose parent pid equals the job's there, without comparing start times, so `jobstop` can take a stranger
---along whose dead parent had that pid before. The sidecar starts no processes of its own.
---@param jid integer
local function stop_sidecar(jid)
  if fn.has("win32") == 1 then
    local ok, pid = pcall(fn.jobpid, jid)
    if ok and pid and pid > 0 then
      vim.uv.kill(pid, "sigkill")
      if fn.jobwait({ jid }, REAP_MS)[1] ~= -1 then
        return
      end
    end
  end
  pcall(fn.jobstop, jid)
end

-- Kill the sidecar when Neovim exits. Registered on the first successful start (not at require time),
-- so loading this module has no side effect; there is nothing to kill before a sidecar exists.
local exit_hook_registered = false
local function register_exit_hook()
  if exit_hook_registered then
    return
  end
  exit_hook_registered = true
  require("lib.nvim.bindings.autocmd").create("VimLeavePre", function()
    if state.jid and state.jid > 0 then
      stop_sidecar(state.jid)
    end
  end, {
    group = "language_nvim_cspell_server",
    desc = "[language] stop cspell sidecar",
  })
end

---@internal
---Ensure the sidecar is running, then call `cb(ok)`.
---@param cfg LanguageSpellCfg
---@param cb fun(ok: boolean)
---@return nil
local function ensure_started(cfg, cb)
  if state.ready then
    cb(true)
    return
  end
  if state.failed then
    cb(false)
    return
  end
  state.start_cbs[#state.start_cbs + 1] = cb
  if state.starting then
    return
  end
  state.starting = true

  resolve(function(ok)
    if not ok or not state.entry then
      state.failed = true
      flush_start(false)
      return
    end
    local script = api.nvim_get_runtime_file("node/cspell_server.js", false)[1]
    if not script then
      state.failed = true
      flush_start(false)
      return
    end
    local jid = fn.jobstart(require("language.util.start_argv")({ "node", script, state.entry }), {
      cwd = state.cwd,
      env = { CSPELL_LANG = language(cfg) },
      on_stdout = on_stdout,
      on_exit = function()
        state.ready = false
        state.jid = nil
        -- Half a line of the ended process would swallow the ready line of the next one.
        state.stdout_buf = ""
        if state.starting then
          -- Gone before its ready line (a node that is too old, a crash while loading): those who wait for the start
          -- are told, and it is not tried again on every scan.
          state.failed = true
          flush_start(false)
        end
        -- Drop any waiting requests.
        local dropped_any = false
        for id, pcb in pairs(state.pending) do
          state.pending[id] = nil
          dropped_any = true
          pcb({})
        end
        if dropped_any then
          warn_once("cspell server: process exited -- showing results from other providers only")
        end
      end,
    })
    if not jid or jid <= 0 then
      state.failed = true
      flush_start(false)
      return
    end
    state.jid = jid
    register_exit_hook()
    -- A sidecar that hangs while loading would leave every waiting check (and the review panel) without an answer.
    state.start_timer = vim.uv.new_timer()
    if state.start_timer then
      state.start_timer:start(
        M.START_TIMEOUT_MS,
        0,
        vim.schedule_wrap(function()
          if not state.starting then
            return
          end
          state.failed = true
          stop_sidecar(jid)
          warn_once("cspell server: not ready in time -- showing results from other providers only")
          flush_start(false)
        end)
      )
    end
    -- `flush_start(true)` fires when the {ready:true} line arrives (on_stdout).
  end)
end

---@internal
---Say once per project that its cspell configuration is left out.
---@param path string  name of the checked buffer
---@return nil
local function say_unused_config(path)
  if path == "" or not putil.is_absolute(path) then
    return
  end
  project.say_unused_cspell(fn.fnamemodify(path, ":h"))
end

-- ── Public: check a buffer scope ────────────────────────────────────────────

---Check the buffer of `scope` via the sidecar. Delivers issues through `cb`.
---@param scope LanguageScope
---@param cfg LanguageSpellCfg
---@param cb fun(issues: LanguageSpellIssue[])
---@return Language.Job
function M.check(scope, cfg, cb)
  local handle = { cancelled = false }
  function handle.cancel()
    handle.cancelled = true
  end

  ensure_started(cfg, function(ok)
    if handle.cancelled then
      return
    end
    local bufnr = scope.bufnr or api.nvim_get_current_buf()
    if not ok or not (state.jid and api.nvim_buf_is_valid(bufnr)) then
      warn_once("cspell server: not running -- showing results from other providers only")
      cb({})
      return
    end

    local lines = api.nvim_buf_get_lines(bufnr, 0, -1, false)
    local path = api.nvim_buf_get_name(bufnr)
    local trust = project.trusted(cfg)
    if not trust then
      say_unused_config(path)
    end
    state.next_id = state.next_id + 1
    local id = state.next_id

    local timer = vim.uv.new_timer()

    ---@internal
    local function close_timer()
      if timer then
        timer:stop()
        pcall(function()
          timer:close()
        end)
        timer = nil
      end
    end

    handle.cancel = function()
      handle.cancelled = true
      state.pending[id] = nil
      close_timer()
    end

    state.pending[id] = function(raw_issues)
      close_timer()
      ---@type LanguageSpellIssue[]
      local out = {}
      -- The sidecar is sent the whole text (a word is judged in its context); a selection or the visible lines get
      -- their own issues only, as from the other providers.
      local range = (scope.kind == "visible" or scope.kind == "selection") and scope.range or nil
      for _, is in ipairs(raw_issues) do
        if not range or (is.lnum >= range.s and is.lnum <= range.e) then
          is.bufnr = bufnr
          is.path = path
          is.kind = "spell"
          is.source = "cspell"
          out[#out + 1] = is
        end
      end
      cb(out)
    end

    -- No timer means no guard; a reply from the server still resolves it.
    if timer then
      local timeout_ms = vim.tbl_get(cfg, "providers", "cspell_server", "timeout_ms")
      timer:start(timeout_ms or CHECK_TIMEOUT_MS, 0, function()
        vim.schedule(function()
          if state.pending[id] then
            state.pending[id] = nil
            close_timer()
            warn_once("cspell server: check timed out -- showing results from other providers only")
            cb({})
          end
        end)
      end)
    end

    fn.chansend(state.jid, vim.json.encode({
      id = id,
      text = table.concat(lines, "\n"),
      path = path,
      suggestions = true,
      trust = trust,
    }) .. "\n")
  end)

  return handle
end

return M
