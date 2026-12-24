---@module 'language.spell.providers.project_config'
---@brief Whether a project's own spell checker configuration counts, and what is said when it does not.
---@description
--- The configuration of a checked-out project is somebody else's: codespell takes any of its options from there
--- (also the one that changes files), cspell can run code from it. `spell.providers.trust_project_config` lets it
--- count; without the option the first scan of such a project says once that it does not.

local fn = vim.fn

local M = {}

---@type table<string, true>  what was said already in this session
local said = {}

---@param cfg LanguageSpellCfg|nil
---@return boolean
function M.trusted(cfg)
  local providers = cfg and cfg.providers
  return providers ~= nil and providers.trust_project_config == true
end

---Say `msg` about the project in `dir`, once per session, tool and project.
---@param tool string
---@param dir string
---@param msg string
---@return nil
function M.say_once(tool, dir, msg)
  local key = tool .. "\0" .. (vim.uv.fs_realpath(dir) or dir)
  if said[key] then
    return
  end
  said[key] = true
  require("lib.nvim.notify").create("[language.spell]").info(tool .. ": " .. msg)
end

---Say once that the configuration `file` of the project in `dir` is not used.
---@param tool string
---@param dir string
---@param file string
---@return nil
function M.say_unused(tool, dir, file)
  M.say_once(
    tool,
    dir,
    ("%s in %s is not used; spell.providers.trust_project_config = true lets it count"):format(
      file,
      fn.fnamemodify(dir, ":~")
    )
  )
end

return M
