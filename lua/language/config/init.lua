---@module 'language.config'
---@brief Merges user options (from setup()) over the plugin's defaults.
---@description
--- See config/DEFAULTS.lua for the default values and config/@types for their
--- types. Use `get()` to read the active configuration; never mutate the
--- returned table.

require("language.config.@types")

local M = {}

---@type LanguageConfig
local defaults = require("language.config.DEFAULTS")

--- Only the top-level keys are checked: below them the defaults leave options out on purpose
--- (`spell.providers.native.spelllang = nil` means "inherit 'spelllang'", `custom` is nil), so a
--- schema inferred from the defaults would call a real option unknown.
local ANY = "boolean|number|string|table|function"
---@type table<string, string>
local SCHEMA = {}
for key in pairs(defaults) do
  SCHEMA[key] = ANY
end

--- The values of `spell.default_scope` (LanguageSpellScopeKind) and `spell.live_scope` (LanguageLiveScopeKind).
local SPELL_SCOPES = { "buffer", "visible", "cwd", "path" }
local LIVE_SCOPES = { "visible", "buffer" }

local cfg = require("lib.lua.config").new(defaults, {
  name = "language",
  schema = SCHEMA,
  normalize = function(opts)
    -- The spell scopes: `selection`/`cword` exist for :Translate only, and the live scan knows the
    -- visible range or the whole buffer. A value outside these would be taken without a word.
    if type(opts.spell) == "table" then
      for _, field in ipairs({ { "default_scope", SPELL_SCOPES }, { "live_scope", LIVE_SCOPES } }) do
        local name, allowed = field[1], field[2]
        local value = opts.spell[name]
        if value ~= nil and not vim.list_contains(allowed, value) then
          error(
            ("opts.spell.%s: %s is not a spell scope (%s)"):format(
              name,
              vim.inspect(value),
              table.concat(allowed, ", ")
            ),
            0
          )
        end
      end
    end
    -- The sidecar's guard is a timer: it takes a whole number of milliseconds above zero only.
    local sidecar = vim.tbl_get(opts, "spell", "providers", "cspell_server")
    if sidecar ~= nil then
      vim.validate("opts.spell.providers.cspell_server", sidecar, "table")
      vim.validate("opts.spell.providers.cspell_server.timeout_ms", sidecar.timeout_ms, function(ms)
        return ms == nil or (type(ms) == "number" and ms > 0 and ms % 1 == 0)
      end, "a whole number of milliseconds above 0")
    end
    -- `dictate`: a wrong value would only show once somebody has spoken.
    local dictate = opts.dictate
    if dictate ~= nil then
      vim.validate("opts.dictate", dictate, "table")
      vim.validate("opts.dictate.input", dictate.input, function(input)
        if input == nil then
          return true
        end
        if type(input) ~= "table" or not vim.islist(input) then
          return false
        end
        for _, one in ipairs(input) do
          if type(one) ~= "string" then
            return false
          end
        end
        return true
      end, "a list of ffmpeg arguments")
      vim.validate("opts.dictate.max_seconds", dictate.max_seconds, function(seconds)
        return seconds == nil or (type(seconds) == "number" and seconds > 0)
      end, "a number of seconds above 0")
      vim.validate("opts.dictate.ai", dictate.ai, "table", true)
      vim.validate("opts.dictate.keymaps", dictate.keymaps, "table", true)
    end
    -- The keys of the translate window: a table per action, or a switch for all of them.
    local window_keys = vim.tbl_get(opts, "translate", "keymaps", "window")
    if window_keys ~= nil then
      vim.validate("opts.translate.keymaps.window", window_keys, { "table", "boolean" })
    end
    -- `keymaps = false` / `true` is the agreed boolean spelling of the switch
    -- group (`{ enable = false }`); anything else keeps the default.
    if opts.keymaps ~= nil then
      vim.validate("opts.keymaps", opts.keymaps, { "table", "boolean" })
      opts.keymaps = require("lib.nvim.normalize").normalize_switch_group(opts.keymaps)
    end
    -- `tree`: a switch, or a table with the key(s) of the two tree actions.
    if opts.tree ~= nil then
      vim.validate("opts.tree", opts.tree, { "table", "boolean" })
      if type(opts.tree) == "table" then
        local key = opts.tree.key
        vim.validate("opts.tree.key", key, "table", true)
        -- Named by action. A list here (`key = { "<lhs>" }`, the form of a plugin with one tree
        -- action) and a name that is no action would bind nothing without a word.
        for name in pairs(key or {}) do
          if name ~= "check" and name ~= "translate" then
            error(
              ("opts.tree.key: unknown action %s (check, translate)"):format(vim.inspect(name)),
              0
            )
          end
        end
        for _, action in ipairs({ "check", "translate" }) do
          vim.validate("opts.tree.key." .. action, (key or {})[action], function(lhs)
            if lhs == nil or lhs == false then
              return true
            elseif type(lhs) == "string" then
              return lhs ~= ""
            elseif type(lhs) == "table" and vim.islist(lhs) and #lhs > 0 then
              for _, one in ipairs(lhs) do
                if type(one) ~= "string" or one == "" then
                  return false
                end
              end
              return true
            end
            return false
          end, "a key, a list of keys or false")
        end
      end
    end
  end,
  notify = function(message)
    require("lib.nvim.notify").create("[language]").warn(message)
  end,
})

--- Two actions of the translate window on one key: the window binds them in a fixed order and the later one wins. Said
--- at `setup()`, not found out in the window. The keys stay as set.
---@return nil
local function warn_key_conflicts()
  local window_keys = require("language.translate.window_keys")
  local keys = (cfg.get().translate.keymaps or {}).window
  for _, conflict in ipairs(window_keys.conflicts(keys)) do
    local who = table.concat(conflict.actions, ", ")
    local order = table.concat(window_keys.ORDER, ", ")
    local text =
      "setup(): translate.keymaps.window: %s share the key %s; only the one bound last works (order: %s)"
    require("lib.nvim.notify")
      .create("[language]")
      .warn(text:format(who, conflict.key, order) .. " -- give one of them another key, or false")
  end
end

---Set the options over the defaults. Every call starts from the defaults.
---@param opts LanguageOpts|nil
---@return nil
function M.setup(opts)
  -- A wrong shape fails here with the option's name, not deep inside the merge.
  vim.validate("opts", opts, "table", true)
  cfg.setup(opts)
  warn_key_conflicts()
end

---Return the active configuration.
---@return LanguageConfig
function M.get()
  return cfg.get()
end

return M
