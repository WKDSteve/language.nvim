-- TESTS/spell_write_guard_spec.lua — `spell.guard.block_write_on_error` against typed commands. Neovim treats them
-- differently from a `:write` inside `pcall`, so they are typed into a real editor of their own.

return function(H)
  local dir, cleanup = H.fixture("spell-write-guard")
  local here = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
  local child = vim.fn.jobstart({
    vim.v.progpath,
    "-n",
    "-i",
    "NONE",
    "--headless",
    "--embed",
    "-u",
    here .. "/minimal_init.lua",
  }, { rpc = true })
  local function rpc(...)
    -- At a "Press ENTER" the editor answers nothing but these two calls; the request would wait for ever.
    for _ = 1, 100 do
      if not vim.rpcrequest(child, "nvim_get_mode").blocking then
        break
      end
      vim.rpcrequest(child, "nvim_input", "<CR>")
      vim.wait(10)
    end
    return vim.rpcrequest(child, ...)
  end
  local function lua(code, ...)
    return rpc("nvim_exec_lua", code, { ... })
  end

  local round = 0
  -- Type `keys` and wait until they are worked off: a command typed after them has run. It is repeated because a
  -- stopped write drops what was typed ahead.
  local function type_keys(keys)
    round = round + 1
    rpc("nvim_input", keys)
    H.ok(
      vim.wait(10000, function()
        rpc("nvim_input", ("<Esc>:let g:round = %d<CR>"):format(round))
        return rpc("nvim_eval", "get(g:, 'round')") == round
      end, 50),
      "the editor answers after " .. keys
    )
  end

  local BAD = "zzqqxxguardtest"
  local function disk(name)
    return H.read(dir .. "/" .. name)
  end
  local function modified(name)
    return lua("return vim.bo[vim.fn.bufnr(...)].modified", dir .. "/" .. name)
  end
  -- Three changed files; the one with the misspelled word is current and between the others in the buffer list.
  local function prepare()
    -- Without the buffers of the last round: a changed buffer whose file changed as well opens a dialog.
    lua("vim.cmd('silent! %bwipeout!')")
    for _, name in ipairs({ "a.md", "bad.md", "c.md" }) do
      vim.fn.writefile({ "old" }, dir .. "/" .. name)
    end
    lua(
      [[local dir, bad = ...
      for _, name in ipairs({ "a.md", "bad.md", "c.md" }) do
        vim.fn.bufadd(dir .. "/" .. name)
      end
      for _, name in ipairs({ "a.md", "c.md", "bad.md" }) do
        vim.cmd("silent edit! " .. vim.fn.fnameescape(dir .. "/" .. name))
        vim.bo.filetype = "markdown"
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { name == "bad.md" and bad or "clean text" })
      end]],
      dir,
      BAD
    )
  end

  local ok, err = pcall(function()
    rpc("nvim_ui_attach", 120, 24, {})
    lua([[vim.o.hidden = true
      _G.said = {}
      vim.notify = function(msg) table.insert(_G.said, tostring(msg)) end
      require("language.bindings.autocmds").setup({
        spell = { filetypes = { "markdown" }, guard = { block_write_on_error = true } },
      })]])

    for _, keys in ipairs({
      ":w<CR>",
      ":wq<CR>",
      ":x<CR>",
      "ZZ",
      ":silent! w<CR>",
      ":silent! wq<CR>",
    }) do
      prepare()
      lua("_G.said = {}")
      type_keys(keys)
      H.eq(disk("bad.md"), "old", keys .. ": the file is not written")
      H.eq(modified("bad.md"), true, keys .. ": the text still counts as changed")
      H.contains(
        lua("return table.concat(_G.said, ' ')"),
        "bad.md not saved: 1 spelling",
        keys .. ": says why"
      )
    end

    for _, keys in ipairs({ ":wall<CR>", ":silent! wall<CR>", ":wqall<CR>" }) do
      prepare()
      type_keys(keys)
      H.eq(disk("bad.md"), "old", keys .. ": the file with the issue is not written")
      H.eq(modified("bad.md"), true, keys .. ": and still counts as changed")
      H.eq(disk("a.md"), "clean text", keys .. ": the file before it is")
      -- Neovim ends `:wall` at the first write that is stopped, whatever stops it
      H.eq(disk("c.md"), "old", keys .. ": the one behind it is not reached")
      H.eq(modified("c.md"), true, keys .. ": and still counts as changed")
    end

    for _, keys in ipairs({ ":noautocmd w<CR>", ":w!<CR>" }) do
      prepare()
      type_keys(keys)
      H.eq(disk("bad.md"), BAD, keys .. ": a way out")
      H.eq(modified("bad.md"), false, keys .. ": the text counts as saved")
    end

    -- nothing is left over of a refusal
    prepare()
    type_keys(":w<CR>")
    type_keys("ccclean text<Esc>:w<CR>")
    H.eq(disk("bad.md"), "clean text", "without the misspelled word it is written")
    H.eq(modified("bad.md"), false, "and counts as saved")

    prepare()
    lua("vim.bo.filetype = 'text'")
    type_keys(":w<CR>")
    H.eq(disk("bad.md"), BAD, "another filetype is not checked")

    -- a check that fails does not lock the file
    lua([[local native = require("language.spell.providers.native")
      _G.scan, native.scan_scope = native.scan_scope, function() error("broken check") end]])
    prepare()
    lua("_G.said = {}")
    type_keys(":w<CR>")
    H.eq(disk("bad.md"), BAD, "a check that fails lets the write pass")
    H.contains(lua("return table.concat(_G.said, ' ')"), "broken check", "and says so")
    prepare()
    H.eq(lua("return (pcall(vim.cmd, 'write'))"), true, "also a write out of Lua code")
    H.eq(disk("bad.md"), BAD, "which is written, too")
    lua([[require("language.spell.providers.native").scan_scope = _G.scan]])
  end)

  vim.fn.jobstop(child)
  vim.fn.jobwait({ child }, 5000)
  cleanup()
  if not ok then
    error(err, 0)
  end
end
