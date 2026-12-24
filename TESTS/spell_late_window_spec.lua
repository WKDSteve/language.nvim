-- TESTS/spell_late_window_spec.lua -- the spelling menus stay open for a while: the suggestion goes to the word it was
-- chosen for, wherever that stands by then, and to no equal word at the old position. The menus are stand-ins that
-- answer when the case says so.

return function(H)
  H.tracked(function()
    local api = vim.api
    require("language.config").setup({ spell = { dictionary = { replace_all = false } } })
    local kit = require("ui.kit")
    local item_menu = require("language.spell.ui.item_menu")
    local panel = require("language.spell.ui.panel")
    local real = { select = kit.select, menu = kit.menu, notify = vim.notify, open = panel.open }
    local picker, menu, notes, done

    local passed, err = pcall(function()
      ---@diagnostic disable-next-line: duplicate-set-field
      kit.select = function(opts)
        picker = opts
      end
      ---@diagnostic disable-next-line: duplicate-set-field
      kit.menu = function(opts)
        menu = opts
      end
      ---@diagnostic disable-next-line: duplicate-set-field
      vim.notify = function(message)
        notes[#notes + 1] = tostring(message)
      end

      local buf = api.nvim_create_buf(true, false)
      ---@return LanguageSpellIssue
      local function issue_of_line_2()
        picker, menu, notes, done = nil, nil, {}, 0
        api.nvim_buf_set_lines(buf, 0, -1, false, { "teh one", "teh two", "end" })
        return {
          bufnr = buf,
          path = "x.txt",
          lnum = 2,
          col = 1,
          end_col = 4,
          word = "teh",
          kind = "spell",
          suggestions = { "the" },
        }
      end
      ---@param id string
      local function choose(id)
        for _, item in ipairs(menu.items) do
          if item.id == id then
            item.action()
          end
        end
      end
      local function text()
        return table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), "|")
      end
      ---@param with string[]
      local function line_above(with)
        api.nvim_buf_set_lines(buf, 0, 1, false, with)
      end
      local function open()
        item_menu.open(issue_of_line_2(), function()
          done = done + 1
        end)
      end

      open()
      line_above({ "new", "teh one" })
      choose("suggest")
      picker.on_select("the")
      H.eq(text(), "new|teh one|the two|end", "while the menu is open: the word of the issue")
      H.eq(done, 1, "and it counts as done")

      open()
      choose("suggest")
      line_above({ "new", "teh one" })
      picker.on_select("the")
      H.eq(text(), "new|teh one|the two|end", "while the suggestions are open: that word, too")

      open()
      choose("suggest")
      api.nvim_buf_set_lines(buf, 1, 2, false, { "teh other" })
      picker.on_select("the")
      H.eq(text(), "teh one|teh other|end", "the line was replaced: no edit")
      H.eq(done, 0, "which is not done")
      H.contains(table.concat(notes, "\n"), "not replaced with 'the'", "and the choice is named")

      open()
      choose("replace_all")
      api.nvim_buf_set_lines(buf, 0, 2, false, { "new", "xteh one", "teh two" })
      picker.on_select("the")
      H.eq(text(), "new|xteh one|the two|end", "replace all goes on as before")

      open()
      line_above({ "new", "teh one" })
      choose("jump")
      H.eq(api.nvim_win_get_cursor(0)[1], 3, "jump goes to the word where it is now")

      -- the list of the panel: its rows are positions of the scan
      local again = 0
      ---@diagnostic disable-next-line: duplicate-set-field
      panel.open = function()
        again = again + 1
      end
      local issue = issue_of_line_2()
      panel._render({ kind = "buffer", bufnr = buf }, { max_highlights = 10 }, { issue })
      local list = picker
      list.on_select(nil, 1)
      H.ok(menu ~= nil, "an unchanged text: the menu of the issue")
      H.eq(again, 0, "without another scan")
      menu = nil
      line_above({ "new", "teh one" })
      list.on_select(nil, 1)
      H.eq(menu, nil, "a changed text: no menu for a position that may be another word")
      H.eq(again, 1, "but another scan")
      panel.clear()
    end)

    kit.select, kit.menu, vim.notify, panel.open = real.select, real.menu, real.notify, real.open
    if not passed then
      error(err, 0)
    end
  end)
end
