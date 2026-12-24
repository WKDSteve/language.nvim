-- TESTS/collect_live_and_panel_spec.lua — a live scan that comes while the review panel waits for the cspell sidecar
-- does not take the panel's scan away; a second live scan supersedes the first.

return function(H)
  H.tracked(function()
    local config = require("language.config")
    config.setup({
      spell = {
        live = true,
        live_scope = "buffer",
        filetypes = { "markdown" },
        providers = { buffer = { "native", "cspell_server" } },
      },
    })
    local server = require("language.spell.providers.cspell_server")
    local panel = require("language.spell.ui.panel")
    local list = require("language.spell.ui.list")
    local live = require("language.spell.live")
    local available, check, render, publish =
      server.available, server.check, panel._render, list.publish
    local waiting, events = {}, {}
    server.available = function()
      return true
    end
    ---@diagnostic disable-next-line: duplicate-set-field
    server.check = function(_, _, cb)
      local cancelled = false
      waiting[#waiting + 1] = function()
        if not cancelled then
          cb({})
        end
      end
      return {
        cancel = function()
          cancelled = true
        end,
      }
    end
    panel._render = function()
      events[#events + 1] = "panel"
    end
    list.publish = function()
      events[#events + 1] = "live"
      return {}
    end
    local buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "zzqxa" })
    vim.bo[buf].filetype = "markdown"
    local ok, err = pcall(function()
      panel.open({ kind = "buffer", bufnr = buf }, config.get().spell)
      live.scan(buf)
      live.scan(buf)
      for _, answer in ipairs(waiting) do
        answer()
      end
      H.eq(table.concat(events, " "), "panel live", "the panel opens, the last live scan is shown")
    end)
    server.available, server.check, panel._render, list.publish = available, check, render, publish
    live.detach(buf)
    config.setup({})
    H.ok(ok, tostring(err))
  end)
end
