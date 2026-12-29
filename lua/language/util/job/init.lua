---@module 'language.util.job'
---@brief Cancellable, timed argv process runner (no shell interpolation).
---@description
--- Runs an external command from an argv list — never a shell string — so
--- arbitrary user text (translation payloads) cannot be shell-injected or
--- mis-quoted. Prefers `vim.system` (Neovim 0.10+) and falls back to
--- `jobstart` with a list command. Every job is cancellable and time-bounded;
--- this is the async foundation both domains build on.

local M = {}

---@class Language.Job
---@field cancel fun(): nil    -- kill the process and drop the callback

---@internal
---How long a process may take to end after SIGTERM before it is killed (ms); `jobstop()` waits as long.
---@type integer
M.KILL_AFTER_MS = 2000

---@internal
---Characters that make an argument unsafe to hand to `cmd.exe /c`: libuv
---escapes an embedded quote as \" which cmd.exe does not understand (the quote
---state flips and a following `&` runs as a command), `%VAR%` is expanded even
---inside quotes, and `^ & | < >` or a line break act as cmd.exe syntax in an
---unquoted argument.
local CMD_UNSAFE = '["%%^&|<>\r\n]'

---@internal
---`exepath`, but for a bare name never a file of the current folder, which Windows looks at before $PATH: a
---`typos.cmd` of the checked project would run. With a lib.nvim from before `executable.program` it is `exepath`.
---@param name string
---@return string path  "" when there is none
local function full_path(name)
  local ok, executable = pcall(require, "lib.nvim.cross.executable")
  if name:find("[/\\]") or not ok or type(executable.program) ~= "function" then
    return vim.fn.exepath(name)
  end
  return executable.program(name) or ""
end

---@internal
---Windows can't spawn `.cmd`/`.bat` shims (e.g. npm-installed `cspell`) directly
---via libuv — they must go through `cmd.exe /c`. Real executables (curl.exe …)
---are spawned unchanged. Returns the argv to actually spawn, or `nil` and a
---message when an argument would have to pass through cmd.exe's parser
---unsafely (a translated line like `x" & calc & "y` must never run as a
---command): the call is refused instead.
---@param argv string[]
---@param env? { win32?: boolean, exepath?: fun(name: string): string }  -- test seam; defaults to the real platform
---@return string[]|nil argv, string|nil err
local function resolve_argv(argv, env)
  local win32 = env and env.win32
  if win32 == nil then
    win32 = vim.fn.has("win32") == 1
  end
  if not win32 then
    return argv
  end
  local path = (env and env.exepath or full_path)(argv[1])
  if path == "" then
    return argv
  end
  -- Real executables (curl.exe, typos.exe, …) spawn directly. Anything else —
  -- npm shims (extensionless / .cmd / .bat / .ps1) — must go through cmd.exe,
  -- which resolves it via PATHEXT.
  local lower = path:lower()
  if lower:sub(-4) == ".exe" or lower:sub(-4) == ".com" then
    return argv
  end
  local out = { "cmd.exe", "/c", path }
  for i = 2, #argv do
    if type(argv[i]) == "string" and argv[i]:find(CMD_UNSAFE) then
      return nil,
        ('refusing to run %s through cmd.exe /c: argument %d contains a character cmd.exe would interpret (one of " %% ^ & | < > or a line break); use an .exe instead of a .cmd/.bat shim'):format(
          argv[1],
          i
        )
    end
    out[#out + 1] = argv[i]
  end
  return out
end

M._resolve_argv = resolve_argv

---Run `argv` and deliver the captured result to `on_done` exactly once.
---@param argv string[]                              command + arguments
---@param opts { timeout_ms?: integer, cwd?: string, env?: table<string, string>, stdin?: string, on_done: fun(ok: boolean, out: string, err: string) }
---`env` is added to the environment of this Neovim.
---`stdin`, when given, is written to the process and the pipe is then closed
---(SEC-10: a secret the target CLI accepts on stdin never has to be an argv
---element, which is visible via the process list to any co-resident process).
---@return Language.Job
function M.run(argv, opts)
  opts = opts or {}
  local on_done = opts.on_done or function() end
  local finished = false
  -- Set by `cancel`, also when the process has ended and `on_done` waits for the next tick: a caller that cancelled
  -- never hears of the job again.
  local cancelled = false
  local timer

  ---@type Language.Job
  local job = {
    cancel = function()
      cancelled = true
    end,
  }

  local function stop_timer()
    if timer then
      pcall(function()
        timer:stop()
        timer:close()
      end)
      timer = nil
    end
  end

  local function finish(ok, out, err)
    if finished then
      return
    end
    finished = true
    stop_timer()
    vim.schedule(function()
      if not cancelled then
        on_done(ok, out or "", err or "")
      end
    end)
  end

  local resolved, refused = resolve_argv(argv)
  if not resolved then
    finish(false, "", refused or "refused to run the command")
    return job
  end
  local env = opts.env
  if resolved ~= argv then
    -- cmd.exe cannot be in a network folder: it says so and goes on in the Windows folder, which would be scanned.
    if opts.cwd and opts.cwd:find("^[/\\][/\\]") then
      finish(
        false,
        "",
        ("%s is a script for cmd.exe, which cannot be started in the network folder %s; map it to a drive letter"):format(
          argv[1],
          opts.cwd
        )
      )
      return job
    end
    -- cmd.exe looks for a program in the current folder first: the npm shim of a checker calls "node", and a node.bat
    -- of the checked project would run.
    env = vim.tbl_extend("force", env or {}, { NoDefaultCurrentDirectoryInExePath = "1" })
  end
  argv = require("language.util.start_argv")(resolved)

  if vim.system then
    -- A spawn failure (ENOENT, ENAMETOOLONG on an oversized command line, ...)
    -- makes `vim.system` throw; report it through `on_done` like every other
    -- failure so a caller's progress display can never be left hanging.
    local exited = false
    local spawned, proc = pcall(
      vim.system,
      argv,
      { text = true, cwd = opts.cwd, env = env, stdin = opts.stdin },
      function(o)
        exited = true
        -- libuv reports a process that a signal ended (the OOM killer, a crash) as code 0 plus the signal;
        -- its output is cut short.
        local signal = o.signal or 0
        local err = o.stderr
        if signal ~= 0 and (err == nil or err == "") then
          err = "killed by signal " .. signal
        end
        finish(o.code == 0 and signal == 0, o.stdout, err)
      end
    )
    if not spawned then
      local has_plain, plain = pcall(require, "lib.nvim.cross.executable.plain")
      local msg = tostring(has_plain and plain(proc) or proc):gsub("^.-:%d+:%s*", "")
      finish(false, "", "spawn failed: " .. msg)
      return job
    end
    ---End the process: politely, and by force when it does not react (a handler that hangs, a signal ignored).
    local function terminate()
      pcall(function()
        proc:kill("sigterm")
      end)
      vim.defer_fn(function()
        if not exited then
          pcall(function()
            proc:kill("sigkill")
          end)
        end
      end, M.KILL_AFTER_MS)
    end
    job.cancel = function()
      cancelled = true
      if not finished then
        finished = true
        stop_timer()
        terminate()
      end
    end
    local timeout_ms = opts.timeout_ms
    if timeout_ms and timeout_ms > 0 then
      -- No timer means no timeout guard; the job still runs and still reports.
      timer = vim.uv.new_timer()
      if timer then
        timer:start(timeout_ms, 0, function()
          vim.schedule(function()
            if not finished then
              terminate()
              finish(false, "", "timeout")
            end
          end)
        end)
      end
    end
    return job
  end

  -- Legacy fallback: jobstart with a list command (no shell).
  local stdout, stderr = {}, {}
  local started, jid = pcall(vim.fn.jobstart, argv, {
    cwd = opts.cwd,
    env = env,
    stdin = opts.stdin and "pipe" or nil,
    stdout_buffered = true,
    stderr_buffered = true,
    on_stdout = function(_, data)
      if data then
        stdout = data
      end
    end,
    on_stderr = function(_, data)
      if data then
        stderr = data
      end
    end,
    on_exit = function(_, code)
      finish(code == 0, table.concat(stdout, "\n"), table.concat(stderr, "\n"))
    end,
  })
  if not started or type(jid) ~= "number" or jid <= 0 then
    finish(false, "", "jobstart failed")
    return job
  end
  if opts.stdin then
    vim.fn.chansend(jid, opts.stdin)
    vim.fn.chanclose(jid, "stdin")
  end
  job.cancel = function()
    cancelled = true
    if not finished then
      stop_timer()
      pcall(vim.fn.jobstop, jid)
    end
  end
  local timeout_ms = opts.timeout_ms
  if timeout_ms and timeout_ms > 0 then
    -- No timer means no timeout guard; the job still runs and still reports.
    timer = vim.uv.new_timer()
    if timer then
      timer:start(timeout_ms, 0, function()
        vim.schedule(function()
          if not finished then
            pcall(vim.fn.jobstop, jid)
            finish(false, "", "timeout")
          end
        end)
      end)
    end
  end
  return job
end

return M
