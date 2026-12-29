-- TESTS/spell_jump_spec.lua -- the jump between the spell diagnostics of a buffer shows no float of its own accord, also
-- when the user has one for every jump: `vim.diagnostic.config({ jump = { float = true } })` up to Neovim 0.11,
-- `jump = { on_jump = fn }` from 0.12 on, which deprecates `float`.

return function(H)
  H.tracked(function()
    local api = vim.api
    local spell = require("language.spell")
    local ns = require("language.spell.ui.list").ns
    local real = {
      jump = vim.diagnostic.config().jump,
      open_float = vim.diagnostic.open_float,
      deprecate = vim.deprecate,
    }
    local floats, deprecated = 0, {}
    local function shown()
      floats = floats + 1
    end

    local buf = api.nvim_create_buf(true, false)
    api.nvim_buf_set_lines(buf, 0, -1, false, { "one", "teh two", "teh three" })
    api.nvim_set_current_buf(buf)
    vim.diagnostic.set(ns, buf, {
      { lnum = 1, col = 0, message = "teh" },
      { lnum = 2, col = 0, message = "teh" },
    })
    vim.diagnostic.config({
      jump = vim.fn.has("nvim-0.12") == 1 and { on_jump = shown } or { float = true },
    })
    vim.diagnostic.open_float = shown
    vim.deprecate = function(name)
      deprecated[#deprecated + 1] = name
    end

    local ok, err = pcall(function()
      -- The stand-ins count: a plain jump of Neovim shows the float the user asked for.
      vim.diagnostic.jump({ count = 1, namespace = ns })
      vim.wait(1000, function()
        return floats > 0
      end, 5)
      H.eq(floats, 1, "precondition: a jump of Neovim itself shows the float")

      floats, deprecated = 0, {}
      api.nvim_win_set_cursor(0, { 1, 0 })
      spell.goto_next(2)
      H.eq(api.nvim_win_get_cursor(0)[1], 3, "goto_next(2) goes two diagnostics on")
      spell.goto_prev()
      H.eq(api.nvim_win_get_cursor(0)[1], 2, "goto_prev() goes one back")
      vim.wait(50) -- Neovim opens the float scheduled
      H.eq(floats, 0, "a jump between spell diagnostics shows no float")
      H.eq(table.concat(deprecated, ", "), "", "and calls nothing deprecated")
    end)

    vim.deprecate = real.deprecate
    vim.diagnostic.open_float = real.open_float
    vim.diagnostic.config({ jump = real.jump })
    vim.diagnostic.reset(ns, buf)
    api.nvim_buf_delete(buf, { force = true })
    if not ok then
      error(err, 0)
    end
  end)
end
