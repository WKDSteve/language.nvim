-- TESTS/thesaurus_late_window_spec.lua -- the lookup or the user takes a while: the synonym goes to the word it was
-- asked for, wherever that stands by then, and to no equal word at the old position. The source is a stand-in that
-- answers when the case says so.

return function(H)
  H.tracked(function()
    local api = vim.api
    local thesaurus = require("language.thesaurus")
    local kit = require("ui.kit")
    local answer, menu, notes
    local real_select, real_notify = kit.select, vim.notify

    local passed, err = pcall(function()
      require("language.config").setup({
        thesaurus = {
          enable = true,
          source = "custom",
          custom = function(_, cb)
            answer = function()
              cb({ "swift", "speedy" })
            end
          end,
        },
      })
      ---@diagnostic disable-next-line: duplicate-set-field
      kit.select = function(opts)
        menu = opts
      end
      ---@diagnostic disable-next-line: duplicate-set-field
      vim.notify = function(message)
        notes[#notes + 1] = tostring(message)
      end

      local buf = api.nvim_create_buf(true, false)
      api.nvim_set_current_buf(buf)
      ---@param nth integer|nil
      local function ask(nth)
        notes, menu = {}, nil
        api.nvim_buf_set_lines(buf, 0, -1, false, { "quick one", "quick two", "end" })
        api.nvim_win_set_cursor(0, { 2, 0 })
        thesaurus.replace_under_cursor(nth)
      end
      local function text()
        return table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), "|")
      end

      -- a line above goes: the same word now stands where the asked one stood
      ask(1)
      api.nvim_buf_set_lines(buf, 0, 1, false, { "new", "quick one" })
      answer()
      H.eq(text(), "new|quick one|swift two|end", "during the lookup: the asked word is replaced")

      ask()
      answer()
      api.nvim_buf_set_lines(buf, 0, 0, false, { "new" })
      menu.on_select("speedy", 2)
      H.eq(text(), "new|quick one|speedy two|end", "while the menu is open: the asked word, too")

      ask()
      answer()
      api.nvim_buf_set_lines(buf, 1, 2, false, { "quick other" })
      menu.on_select("speedy", 2)
      H.eq(text(), "quick one|quick other|end", "the line was replaced: no edit")
      H.contains(table.concat(notes, "\n"), "speedy", "and the choice is named")

      ask()
      answer()
      menu.on_cancel()
      local ns = api.nvim_get_namespaces()["lib.nvim.buffer.hold"]
      H.eq(#api.nvim_buf_get_extmarks(buf, ns, 0, -1, {}), 0, "cancelled: nothing is left behind")
    end)

    kit.select, vim.notify = real_select, real_notify
    if not passed then
      error(err, 0)
    end
  end)
end
