-- TESTS/spell_replace_subword_spec.lua — a suggestion chosen for a subword of an identifier (`getUserNmae` reports
-- `Nmae`) with the default `dictionary.replace_all`: it is applied, although `Nmae` is no whole word anywhere.

return function(H)
  H.tracked(function()
    require("language.config").setup({})
    local kit = require("ui.kit")
    local item_menu = require("language.spell.ui.item_menu")
    local select = kit.select
    ---@diagnostic disable-next-line: duplicate-set-field
    kit.select = function(opts)
      opts.on_select(opts.items[1], 1)
    end
    local buf = vim.api.nvim_create_buf(false, true)
    local function choose(id)
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "getUserNmae()" })
      local issue = {
        bufnr = buf,
        lnum = 1,
        col = 8,
        end_col = 12,
        word = "Nmae",
        kind = "spell",
        suggestions = { "Name" },
      }
      local done = 0
      for _, item in
        ipairs(item_menu._items(issue, function()
          done = done + 1
        end))
      do
        if item.id == id then
          item.action()
        end
      end
      return vim.api.nvim_buf_get_lines(buf, 0, -1, false)[1] .. " " .. done
    end
    local ok, err = pcall(function()
      H.eq(choose("suggest"), "getUserName() 1", "Choose suggestion")
      H.eq(choose("replace_all"), "getUserName() 1", "Replace all in buffer")
    end)
    kit.select = select
    H.ok(ok, tostring(err))
  end)
end
