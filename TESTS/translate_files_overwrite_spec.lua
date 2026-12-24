-- TESTS/translate_files_overwrite_spec.lua — a multi-file translation asks once before it overwrites existing files.

return function(H)
  local dir, cleanup = H.fixture("translate-files-overwrite")
  local files = require("language.translate.files")
  require("language.config").setup({ translate = { history = { enable = false } } })
  local api = vim.api
  local LANG = "translate.providers.registry"
  local saved = {
    registry = package.loaded["language." .. LANG],
    kit = package.loaded["ui.kit"],
    confirm = vim.fn.confirm,
    uis = api.nvim_list_uis,
    notify = vim.notify,
  }

  local asked, said, answer = {}, {}, 1
  local during ---@type fun()|nil  what happens while the engine works
  local calls = 0
  package.loaded["language." .. LANG] = {
    resolve = function()
      return {
        translate = function(lines, _, _, _, cb)
          calls = calls + 1
          if during then
            during()
          end
          cb(true, { "T:" .. lines[1] })
        end,
      }
    end,
  }
  -- the picker takes every file
  package.loaded["ui.kit"] = {
    select = function(o)
      local all = {}
      for i in ipairs(o.items) do
        all[i] = i
      end
      o.on_select(nil, all)
    end,
  }
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.fn.confirm = function(question, _, default)
    asked[#asked + 1] = question
    H.eq(default, 2, "No is the default")
    return answer
  end
  api.nvim_list_uis = function()
    return { {} }
  end
  vim.notify = function(msg)
    said[#said + 1] = tostring(msg)
  end

  local function put(name, text)
    vim.fn.writefile({ text }, dir .. "/" .. name)
  end
  local function has(name, text)
    return vim.fn.filereadable(dir .. "/" .. name) == 1 and H.read(dir .. "/" .. name) == text
  end
  -- Run to the end: `process` calls back once, or was not reached at all.
  local real_process = files.process
  local function run(opts)
    asked, said, calls = {}, {}, 0
    local started, done = false, false
    files.process = function(provider, picked, target, mode, _, agreed)
      started = true
      real_process(provider, picked, target, mode, function()
        done = true
      end, agreed)
    end
    files.run("DE", opts)
    H.ok(
      vim.wait(5000, function()
        return done or not started
      end, 5),
      "the run ends"
    )
    return started
  end

  local ok, err = pcall(function()
    local one = { file = dir .. "/a.md", mode = "suffix" }

    put("a.md", "a")
    run(one)
    H.eq(#asked, 0, "a new sibling: no question")
    H.ok(has("a.DE.md", "T:a"), "and it is written")

    -- No is 2, Esc is 0
    for _, no in ipairs({ 2, 0 }) do
      put("a.DE.md", "mine")
      answer = no
      H.eq(run(one), false, "nothing is translated after " .. no)
      H.eq(#asked, 1, "one question")
      H.contains(asked[1], "a.DE.md", "it names the file")
      H.ok(has("a.DE.md", "mine"), "which is kept")
    end

    answer = 1
    run(one)
    H.ok(has("a.DE.md", "T:a"), "Yes overwrites")

    put("a.DE.md", "mine")
    run(vim.tbl_extend("force", one, { force = true }))
    H.eq(#asked, 0, "force does not ask")
    H.ok(has("a.DE.md", "T:a"), "and overwrites")

    api.nvim_list_uis = function()
      return {}
    end
    for _, mode in ipairs({ "suffix", "replace" }) do
      put("a.DE.md", "mine")
      H.eq(run({ file = dir .. "/a.md", mode = mode }), false, "headless: refused, " .. mode)
      H.eq(#asked, 0, "headless: no question")
      H.ok(has("a.DE.md", "mine") and has("a.md", "a"), "headless: the files are kept")
      H.contains(table.concat(said, "\n"), "--force", "headless: the message says how to force it")
    end
    api.nvim_list_uis = function()
      return { {} }
    end

    -- a file that appears while the engine works was in no question
    vim.fn.delete(dir .. "/a.DE.md")
    during = function()
      put("a.DE.md", "new")
    end
    pcall(run, one)
    during = nil
    H.ok(has("a.DE.md", "new"), "a file that appeared meanwhile is kept")

    -- unsaved changes in a buffer of the sibling: left out in any case, so there is no question about it
    local buf = vim.fn.bufadd(dir .. "/a.DE.md")
    vim.fn.bufload(buf)
    api.nvim_buf_set_lines(buf, 0, -1, false, { "unsaved" })
    for _, force in ipairs({ false, true }) do
      run(vim.tbl_extend("force", one, { force = force }))
      H.eq(#asked, 0, "unsaved changes: no question")
      H.ok(has("a.DE.md", "new"), "unsaved changes: the file is kept, forced or not")
      H.contains(said[#said], "a.DE.md", "unsaved changes: named at the end")
    end
    api.nvim_buf_delete(buf, { force = true })

    -- several files: one question for all
    vim.fn.delete(dir, "rf")
    vim.fn.mkdir(dir .. "/src", "p")
    for i = 1, 8 do
      put(("src/f%d.md"):format(i), "x")
      if i <= 7 then
        put(("src/f%d.DE.md"):format(i), "mine")
      end
    end
    -- the picker lists the siblings, too: take the originals only
    package.loaded["ui.kit"].select = function(o)
      local mine = {}
      for i, rel in ipairs(o.items) do
        if not rel:find(".DE.", 1, true) then
          mine[#mine + 1] = i
        end
      end
      o.on_select(nil, mine)
    end
    answer = 2
    H.eq(run({ dir = dir .. "/src", mode = "suffix" }), false, "No translates none of them")
    H.eq(#asked, 1, "one question for the whole run")
    H.contains(asked[1], "7 of 8", "with the count")
    H.contains(asked[1], "f5.DE.md and 2 more", "and the first names")
    H.eq(vim.fn.filereadable(dir .. "/src/f8.DE.md"), 0, "the new one is not written either")
    answer = 1
    run({ dir = dir .. "/src", mode = "suffix" })
    H.ok(has("src/f1.DE.md", "T:x") and has("src/f8.DE.md", "T:x"), "Yes writes all")

    -- replace asked before, too; force skips that
    run({ file = dir .. "/src/f1.md", mode = "replace", force = true })
    H.eq(#asked, 0, "force: replace does not ask")
    H.ok(has("src/f1.md", "T:x"), "and replaces")
  end)

  files.process = real_process
  package.loaded["language." .. LANG] = saved.registry
  package.loaded["ui.kit"] = saved.kit
  vim.fn.confirm, api.nvim_list_uis, vim.notify = saved.confirm, saved.uis, saved.notify
  require("language.config").setup({})
  cleanup()
  if not ok then
    error(err, 0)
  end
end
