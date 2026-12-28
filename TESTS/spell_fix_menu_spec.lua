-- TESTS/spell_fix_menu_spec.lua -- the suggestion menu of `<leader>z=` takes the number that is typed. It used to be
-- opened with `:normal! z=`, which cancels the menu before anything can be typed into it.

return function(H)
  H.tracked(function()
    local api = vim.api
    require("language.config").setup({
      spell = {
        providers = { buffer = { "native" } },
        ui = { view = "quickfix" },
        keymaps = { fix = "<F5>" },
      },
    })
    local spell = require("language.spell")
    local buf = api.nvim_create_buf(true, false)
    local before = api.nvim_get_current_buf()
    api.nvim_set_current_buf(buf)
    local win = api.nvim_get_current_win()
    local notify = vim.notify
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.notify = function() end

    local passed, err = pcall(function()
      api.nvim_buf_set_lines(buf, 0, -1, false, { "We recieve a leter." })
      spell.run("en", "buffer")
      api.nvim_set_current_win(win)
      api.nvim_win_set_cursor(win, { 1, 3 })
      local second = vim.fn.spellsuggest("recieve", 2)[2]

      -- Neovim 0.13 asks through `vim.ui.select`, 0.11 and 0.12 read the number that is typed.
      local select = vim.ui.select
      ---@diagnostic disable-next-line: duplicate-set-field
      vim.ui.select = function(items, _, on_choice)
        on_choice(items[2], 2)
      end
      api.nvim_feedkeys(vim.keycode("<F5>2<CR>"), "xt", false)
      vim.ui.select = select
      H.eq(
        api.nvim_buf_get_lines(buf, 0, -1, false)[1],
        "We " .. second .. " a leter.",
        "the second suggestion is put in"
      )
      H.ok(
        vim.wait(3000, function()
          return vim.fn.expand("<cword>") == "leter"
        end, 10),
        "then the cursor goes on to the next one"
      )
    end)

    spell.clear()
    vim.notify = notify
    vim.cmd("silent! cclose")
    api.nvim_set_current_win(win)
    api.nvim_set_current_buf(before)
    api.nvim_buf_delete(buf, { force = true })
    assert(passed, err)
  end)
end
