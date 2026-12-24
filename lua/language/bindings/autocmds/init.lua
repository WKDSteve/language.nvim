---@module 'language.bindings.autocmds'
---@brief Autocommands: per-buffer spell-session GC and optional live scan.
---@description
--- Event-bundled under a single augroup. The live scan is opt-in
--- (`spell.live`) and debounced; it is only armed when enabled so there is no
--- overhead otherwise. Live scanning is decoupled from the
--- on-demand panel/session — it keeps inline diagnostics fresh for configured
--- filetypes as you edit (see `language.spell.live`).
local autocmd = require("lib.nvim.bindings.autocmd")
local notify = require("lib.nvim.notify").create("[language]")

local M = {}

---@param cfg LanguageConfig
---@return nil
function M.setup(cfg)
  local spell_cfg = cfg.spell or {}
  local group = autocmd.group("language_nvim", true)

  -- Garbage-collect per-buffer spell-session state when a buffer is deleted,
  -- and detach any live diagnostics.
  autocmd.create("BufDelete", function(ev)
    local ok, spell = pcall(require, "language.spell")
    if ok and type(spell.on_buf_delete) == "function" then
      spell.on_buf_delete(ev.buf)
    end
    local ok_live, live = pcall(require, "language.spell.live")
    if ok_live then
      live.detach(ev.buf)
    end
  end, {
    group = group,
    desc = "[language] GC spell state / detach live diagnostics",
  })

  -- Optional debounced live scan (opt-in). Decoupled from sessions: it scans
  -- configured filetypes and publishes inline diagnostics as you edit.
  if spell_cfg.live then
    local function live_scan(ev)
      local ok, live = pcall(require, "language.spell.live")
      if ok then
        live.scan(ev.buf)
      end
    end
    local function live_change(ev)
      local ok, live = pcall(require, "language.spell.live")
      if ok then
        live.on_change(ev.buf)
      end
    end

    -- Initial scan when a matching buffer becomes visible / gets its filetype.
    autocmd.create({ "BufWinEnter", "FileType" }, function(ev)
      vim.schedule(function()
        live_scan(ev)
      end)
    end, {
      group = group,
      desc = "[language] Live spell scan on enter",
    })

    -- Rescan on edits.
    autocmd.create({ "TextChanged", "InsertLeave" }, live_change, {
      group = group,
      desc = "[language] Debounced live spell scan on change",
    })

    -- Follow the viewport when scanning only the visible range.
    if spell_cfg.live_scope == "visible" then
      autocmd.create("WinScrolled", live_change, {
        group = group,
        desc = "[language] Live spell rescan on scroll (visible scope)",
      })
    end
  end

  -- Optional guard: abort `:w` on configured filetypes while spelling errors
  -- remain (grammar is advisory and never blocks). Bypass with `:w!` or `:noautocmd w`.
  if spell_cfg.guard and spell_cfg.guard.block_write_on_error then
    local function ft_matches(bufnr)
      local ft = vim.bo[bufnr].filetype
      for _, f in ipairs(spell_cfg.filetypes or {}) do
        if f == ft then
          return true
        end
      end
      return false
    end

    ---@param bufnr integer
    ---@return integer  spelling issues that are not on the ignore list
    local function count_issues(bufnr)
      local scope = { kind = "buffer", bufnr = bufnr }
      local sp = require("language.config").get().spell
      local issues = require("language.spell.providers.native").scan_scope(scope, sp)
      return #require("language.spell.core.ignore").filter(issues)
    end

    -- Only marks the buffer, the command below stops the write: Neovim writes the file all the same when a Lua
    -- callback raises an error, unless the write itself runs inside a `pcall`.
    autocmd.create("BufWritePre", function(ev)
      vim.b[ev.buf].language_write_refused = nil
      -- Own `pcall`: the wrapper reports with an error, and that would stop a `:write` out of Lua code.
      local ok, count = pcall(function()
        return vim.v.cmdbang == 0 and ft_matches(ev.buf) and count_issues(ev.buf) or 0
      end)
      local message
      if not ok then
        message = ("spell check failed, saved without it: %s"):format(tostring(count))
      elseif count > 0 then
        vim.b[ev.buf].language_write_refused = true
        message = ("%s not saved: %d spelling issue(s) (:w! saves all the same)"):format(
          vim.fn.fnamemodify(vim.api.nvim_buf_get_name(ev.buf), ":t"),
          count
        )
      end
      if message then
        -- After the command: `:silent! w` would swallow it.
        vim.schedule(function()
          notify.warn(message)
        end)
      end
    end, {
      group = group,
      desc = "[language] block write on spelling errors",
    })
    -- `interrupt()` and not `:throw`, which `:silent! w` drops. Not through the wrapper, which takes Lua callbacks
    -- only (and an interrupt in one of those stops nothing); the entry above stands for both in the bindings list.
    vim.api.nvim_create_autocmd("BufWritePre", {
      group = group,
      command = "if exists('b:language_write_refused')"
        .. " | unlet b:language_write_refused | call interrupt() | endif",
      desc = "[language] stop the write the spell check refused",
    })
  end
end

return M
