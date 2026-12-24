-- TESTS/translate_forced_target_spec.lua — a per-language key that is given up before its motion does not decide the
-- language of the next run.

return function(H)
  H.tracked({ options = { "operatorfunc" } }, function()
    local config = require("language.config")
    config.setup({
      translate = {
        default_target = "EN",
        keymaps = { operator = "gzt", visual = "gzt", to = { FR = "gzf" } },
      },
    })
    require("language.bindings.keymaps").setup(config.get(), false)
    local translate = require("language.translate")
    local run_region = translate.run_region
    local targets = {}
    ---@diagnostic disable-next-line: duplicate-set-field
    translate.run_region = function(lang)
      targets[#targets + 1] = lang
    end
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_win_set_buf(0, buf)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "ein Wort" })
    local function press(keys)
      vim.api.nvim_feedkeys(vim.keycode(keys), "xt", false)
    end
    local ok, err = pcall(function()
      press("gzfiw")
      press("gzf<Esc>")
      press("gztiw")
      press("gzf<Esc>")
      press("viwgzt")
      H.eq(table.concat(targets, " "), "FR EN EN", "the given up keys leave nothing behind")
    end)
    translate.run_region = run_region
    config.setup({})
    H.ok(ok, tostring(err))
  end)
end
