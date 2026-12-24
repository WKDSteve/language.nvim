---@module 'language.translate.window_keys'
---@brief The actions of the interactive translate window and the keys `setup()` gives them.
---@description
--- `translate.keymaps.window` names an action and gives it a key, a list of keys or `false` (no key); `window = false`
--- binds none. `language.translate.window` binds them on its input buffer through `lib.nvim.bindings.keymap`.
--- Two actions on one key in one mode cannot both work: `conflicts` finds them so `setup()` can say it.

local M = {}

--- The actions, in the order the window binds them.
---@type string[]
M.ORDER = { "close", "close_insert", "retarget", "reverse", "history", "copy" }

--- The mode each action is bound in. Actions live in NORMAL mode so that insert-mode typing keeps its native keys.
---@type table<string, string>
M.MODES = {
  close = "n",
  close_insert = "i",
  retarget = "n",
  reverse = "n",
  history = "n",
  copy = "n",
}

---@internal
---@param value any
---@return string[]
local function list(value)
  if type(value) == "string" then
    return { value }
  elseif type(value) == "table" then
    return value
  end
  return {}
end

--- The actions that share a key in one mode, in binding order.
---@param keys table<string, string|string[]|false>|false|nil  the resolved `translate.keymaps.window`
---@return { key: string, actions: string[] }[] conflicts  `key` as the first action spells it
function M.conflicts(keys)
  local order, by_key = {}, {}
  if type(keys) ~= "table" then
    return order
  end
  for _, action in ipairs(M.ORDER) do
    local seen = {}
    for _, lhs in ipairs(list(keys[action])) do
      if type(lhs) == "string" and lhs ~= "" then
        -- `<C-l>` and `<C-L>` are one key
        local id = M.MODES[action] .. " " .. vim.keycode(lhs)
        if not seen[id] then
          seen[id] = true
          if not by_key[id] then
            by_key[id] = { key = lhs, actions = {} }
            order[#order + 1] = by_key[id]
          end
          table.insert(by_key[id].actions, action)
        end
      end
    end
  end
  return vim.tbl_filter(function(entry)
    return #entry.actions > 1
  end, order)
end

return M
