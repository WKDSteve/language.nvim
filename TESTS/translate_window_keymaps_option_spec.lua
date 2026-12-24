-- TESTS/translate_window_keymaps_option_spec.lua — `translate.keymaps.window`: the keys of the interactive translate window
-- keep their defaults, can be moved, switched off one by one or all at once, and two actions on one key are said.

return function(H)
  H.tracked(function()
    local config = require("language.config")
    local window = require("language.translate.window")
    local notify = vim.notify
    local said = {}
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.notify = function(message)
      said[#said + 1] = tostring(message)
    end

    ---Open the window with `translate.keymaps.window = keys`; the lhs bound on its input buffer, per mode.
    local function bound(keys)
      said = {}
      config.setup(keys == nil and {} or { translate = { keymaps = { window = keys } } })
      window.open({ target = "EN" })
      local buf = window._state().input_buf
      local out = {}
      for _, mode in ipairs({ "n", "i" }) do
        for _, map in ipairs(vim.api.nvim_buf_get_keymap(buf, mode)) do
          out[#out + 1] = mode .. " " .. vim.fn.keytrans(vim.keycode(map.lhs))
        end
      end
      window.close()
      table.sort(out)
      return table.concat(out, ", ")
    end

    local function warnings()
      return vim.tbl_filter(function(message)
        return message:find("share the key", 1, true) ~= nil
      end, said)
    end

    local ok, err = pcall(function()
      local defaults = "i <C-C>, n <C-H>, n <C-L>, n <C-R>, n <C-Y>, n <Esc>, n q"
      H.eq(bound(nil), defaults, "the default keys")
      H.eq(#warnings(), 0, "which do not collide")

      H.eq(
        bound({ close = "Q", copy = { "gy", "Y" }, history = false }),
        "i <C-C>, n <C-L>, n <C-R>, n Q, n Y, n gy",
        "a key moves (a list replaces the default list), false drops one action"
      )
      H.eq(bound(false), "", "window = false binds none")
      H.eq(bound(nil), defaults, "and the next setup() has the defaults again")

      bound({ copy = "<C-L>" })
      local found = warnings()
      H.eq(#found, 1, "two actions on one key are said once")
      H.ok(found[1]:find("retarget, copy", 1, true) ~= nil, "naming both: " .. found[1])

      -- One key in two modes is no collision.
      bound({ close_insert = "q" })
      H.eq(#warnings(), 0, "normal and insert mode are apart")

      H.eq(
        (pcall(config.setup, { translate = { keymaps = { window = "q" } } })),
        false,
        "setup() refuses a window value that is no table and no switch"
      )
    end)

    window.close()
    config.setup({})
    vim.notify = notify
    H.ok(ok, tostring(err))
  end)
end
