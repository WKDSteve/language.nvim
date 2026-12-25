-- TESTS/spell_late_jump_spec.lua -- the list of the review panel and the menu of an issue stay open while another window
-- is entered. The jump goes to the window the panel was opened in, and over no buffer nobody asked about. The list, the
-- menu and the suggestions are stand-ins that answer when the case says so.

return function(H)
  H.tracked(function()
    local api = vim.api
    require("language.config").setup({ spell = { ui = { lsp_refresh_delay_ms = 0 } } })
    local kit = require("ui.kit")
    local collect = require("language.spell.core.collect")
    local panel = require("language.spell.ui.panel")
    local real = {
      select = kit.select,
      menu = kit.menu,
      notify = vim.notify,
      gather = collect.gather,
      index = kit.chooser.current_index,
      close = kit.chooser.close,
      code_action = vim.lsp.buf.code_action,
    }
    local first = api.nvim_get_current_win()
    local list, menu, notes, gathered, fixed_in, float

    local buf = api.nvim_create_buf(true, false)
    local a, b
    ---@param grammar boolean
    local function windows(grammar)
      api.nvim_set_current_win(first)
      vim.cmd("silent! only!")
      list, menu, notes, gathered, fixed_in = nil, nil, {}, nil, nil
      api.nvim_buf_set_lines(buf, 0, -1, false, { "one", "teh two", "end" })
      vim.cmd.enew()
      b = { win = first, buf = api.nvim_get_current_buf() }
      vim.cmd.new()
      a = { win = api.nvim_get_current_win(), buf = api.nvim_get_current_buf() }
      return {
        bufnr = buf,
        path = "x.txt",
        lnum = 2,
        col = 1,
        end_col = 4,
        word = "teh",
        kind = grammar and "grammar" or "spell",
      }
    end

    ---@param id "jump"|"lsp_fix"
    local ways = {
      ["the menu"] = function(id)
        list.on_select(nil, 1)
        return function()
          for _, item in ipairs(menu.items) do
            if item.id == id then
              item.action()
            end
          end
        end
      end,
      ["a key of the list"] = function(id)
        local lhs = id == "jump" and "gd" or "L"
        local map = api.nvim_buf_call(float, function()
          return vim.fn.maparg(lhs, "n", false, true)
        end)
        return map.callback
      end,
    }

    ---Open the panel in `a`, go to `b`, act there.
    local function detour(way, id, before)
      local issue = windows(id == "lsp_fix")
      panel.open({ kind = "buffer", bufnr = buf }, { max_highlights = 10 })
      api.nvim_set_current_win(b.win) -- the scan takes its time, too
      gathered({ issue })
      local act = ways[way](id)
      if before then
        before()
      end
      act()
    end
    local function said()
      return table.concat(notes, "|")
    end

    local passed, err = pcall(function()
      float = api.nvim_create_buf(false, true)
      ---@diagnostic disable: duplicate-set-field
      kit.select = function(opts)
        list = opts
        return { bufnr = float }
      end
      kit.menu = function(opts)
        menu = opts
      end
      kit.chooser.current_index = function()
        return 1
      end
      kit.chooser.close = function() end
      collect.gather = function(_, _, cb)
        gathered = cb
      end
      vim.notify = function(message)
        notes[#notes + 1] = tostring(message)
      end
      vim.lsp.buf.code_action = function()
        fixed_in = api.nvim_get_current_win()
      end
      ---@diagnostic enable: duplicate-set-field

      for way in pairs(ways) do
        for _, id in ipairs({ "jump", "lsp_fix" }) do
          local what = ("%s, %s"):format(way, id)
          detour(way, id)
          H.eq(api.nvim_win_get_buf(b.win), b.buf, what .. ": the other window keeps its buffer")
          H.eq(api.nvim_win_get_buf(a.win), buf, what .. ": the text is in the window of the panel")
          H.eq(api.nvim_get_current_win(), a.win, what .. ": with the focus")
          H.eq(api.nvim_win_get_cursor(a.win)[1], 2, what .. ": on the word")
          H.eq(fixed_in, id == "lsp_fix" and a.win or nil, what .. ": the fix is asked for there")

          for how, before in pairs({
            closed = function()
              api.nvim_win_close(a.win, true)
            end,
            ["other buffer"] = function()
              api.nvim_win_set_buf(a.win, api.nvim_create_buf(true, false))
            end,
            ["changed text"] = function()
              api.nvim_buf_set_lines(buf, 0, -1, false, { "other", "text" })
            end,
          }) do
            local case = what .. ", " .. how
            detour(way, id, before)
            H.eq(api.nvim_win_get_buf(b.win), b.buf, case .. ": the other window keeps its buffer")
            H.eq(api.nvim_get_current_win(), b.win, case .. ": the focus stays")
            H.eq(fixed_in, nil, case .. ": no fix")
            H.ok(said() ~= "", case .. ": it is said")
          end
        end
      end

      -- the buffer of the issue is gone: its position is not one of the file
      detour("the menu", "jump", function()
        api.nvim_buf_delete(buf, { force = true })
      end)
      H.eq(api.nvim_win_get_buf(a.win), a.buf, "the buffer is gone: nothing is opened")
      H.eq(api.nvim_win_get_buf(b.win), b.buf, "the buffer is gone: nor in the other window")
      H.ok(said() ~= "", "the buffer is gone: it is said")
      panel.clear()
    end)

    vim.wait(30) -- the scan after a fix still meets the stand-ins
    kit.select, kit.menu, vim.notify, collect.gather =
      real.select, real.menu, real.notify, real.gather
    kit.chooser.current_index, kit.chooser.close = real.index, real.close
    vim.lsp.buf.code_action = real.code_action
    api.nvim_set_current_win(first)
    vim.cmd("silent! only!")
    if not passed then
      error(err, 0)
    end
  end)
end
