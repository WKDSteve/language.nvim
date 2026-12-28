-- TESTS/spell_default_scope_spec.lua — `:Spellcheck` without a scope word and a range takes `spell.default_scope`;
-- a path scope that names nothing says so; removed options are still accepted by setup().

return function(H)
  H.tracked(function()
    local config = require("language.config")
    local real_spell = package.loaded["language.spell"]
    local real_panel = package.loaded["language.spell.ui.panel"]
    local orig_notify = vim.notify

    ---@type string[]
    local said = {}
    vim.notify = function(msg)
      said[#said + 1] = tostring(msg)
    end

    local buf = vim.api.nvim_create_buf(true, false)
    local lines = {}
    for i = 1, 100 do
      lines[i] = "line " .. i
    end
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.api.nvim_set_current_buf(buf)

    require("language.bindings.usrcmds").setup()

    ---@type { lang: string|nil, scope: table }
    local seen
    ---@param default_scope string
    ---@param cmd string
    local function run(default_scope, cmd)
      config.setup({ spell = { default_scope = default_scope } })
      seen = nil
      package.loaded["language.spell"] = {
        run = function(lang, scope)
          seen = { lang = lang, scope = scope }
        end,
      }
      vim.cmd(cmd)
      package.loaded["language.spell"] = real_spell
      H.ok(seen, cmd .. " reaches spell.run")
      return seen.scope
    end

    H.eq(run("buffer", "Spellcheck").kind, "buffer", "the default stays the buffer")
    local visible = run("visible", "Spellcheck")
    H.eq(visible.kind, "visible", "default_scope = visible")
    H.eq(visible.range.s, vim.fn.line("w0"), "from the first visible line")
    H.eq(visible.range.e, vim.fn.line("w$"), "to the last visible line")
    H.eq(run("cwd", "Spellcheck en").kind, "cwd", "a language alone is no scope word")
    H.eq(seen.lang, "en", "and the language is still passed")
    H.eq(run("cwd", "Spellcheck buffer").kind, "buffer", "a scope word wins")
    H.eq(run("cwd", "2,3Spellcheck").kind, "selection", "a range wins")
    H.eq(run("path", "Spellcheck path=x.md").kind, "path", "a named path")
    H.eq(seen.scope.path, "x.md", "with its name")

    -- a path scope without a path, through the real module -----------------------
    package.loaded["language.spell"] = nil
    local spell = require("language.spell")
    local spelllang = require("language.util.bufopt").get(buf, "spelllang")
    for _, case in ipairs({
      { "path", "Spellcheck" },
      { "buffer", "Spellcheck path" },
      { "buffer", "Spellcheck en path" },
    }) do
      config.setup({ spell = { default_scope = case[1], ui = { view = "quickfix" } } })
      said = {}
      vim.cmd(case[2])
      H.contains(table.concat(said, "\n"), "path=<p>", case[2] .. " says what is missing")
      H.eq(
        require("language.util.bufopt").get(buf, "spelllang"),
        spelllang,
        case[2] .. " leaves 'spelllang' alone"
      )
    end

    -- the panel key / a Lua call without a scope ----------------------------------
    local panel_scope
    package.loaded["language.spell.ui.panel"] = {
      open = function(scope)
        panel_scope = scope
      end,
      clear = function() end,
    }
    config.setup({ spell = { default_scope = "visible" } })
    spell.open_panel()
    H.eq(panel_scope.range.e, vim.fn.line("w$"), "open_panel() gets the visible range")

    panel_scope, said = nil, {}
    config.setup({ spell = { default_scope = "path" } })
    spell.open_panel()
    H.eq(panel_scope, nil, "no panel for a path that names nothing")
    H.contains(table.concat(said, "\n"), "path=<p>", "open_panel() says it, too")

    -- a Lua call with the bare word "path" ----------------------------------------
    config.setup({ spell = { default_scope = "buffer", ui = { view = "quickfix" } } })
    for _, word in ipairs({ "path", "path=" }) do
      said = {}
      spell.run(nil, word)
      H.contains(
        table.concat(said, "\n"),
        "path=<p>",
        "run(nil, " .. word .. ") says what is missing"
      )
      H.excludes(table.concat(said, "\n"), "spelling", "and checks nothing")

      panel_scope, said = nil, {}
      spell.open_panel(word)
      H.eq(panel_scope, nil, "no panel for open_panel(" .. word .. ")")
      H.contains(table.concat(said, "\n"), "path=<p>", "open_panel(" .. word .. ") says it, too")
    end

    -- removed options: accepted, without a message ---------------------------------
    said = {}
    local ok = pcall(config.setup, {
      spell = {
        ui = { preview = false, group_by = "none" },
        providers = { order = { "native" } },
      },
      translate = { default_input = "clipboard" },
    })
    H.ok(ok, "setup() with the removed options does not fail")
    vim.wait(50)
    H.eq(table.concat(said, "\n"), "", "and says nothing")
    config.setup({})
    H.eq(config.get().spell.ui.preview, nil, "no default for spell.ui.preview")
    H.eq(config.get().spell.ui.group_by, nil, "no default for spell.ui.group_by")
    H.eq(config.get().spell.providers.order, nil, "no default for spell.providers.order")
    H.eq(config.get().translate.default_input, nil, "no default for translate.default_input")

    vim.notify = orig_notify
    package.loaded["language.spell"] = real_spell
    package.loaded["language.spell.ui.panel"] = real_panel
  end)
end
