-- TESTS/translate_files_unsaved_spec.lua — files to be written that have unsaved changes in an
-- open buffer are left out: the file itself in `replace` mode, the sibling in `suffix` mode.

return function(H)
  H.tracked(function()
    local dir, cleanup = H.fixture("translate-files-unsaved")
    local files = require("language.translate.files")
    require("language.config").setup({ translate = { history = { enable = false } } })
    local api = vim.api
    local real_notify = vim.notify
    local said, sent, bufs = {}, {}, {}
    vim.notify = function(msg)
      said[#said + 1] = tostring(msg)
    end

    local function put(name)
      vim.fn.writefile({ name }, dir .. "/" .. name)
    end
    local function open(name)
      local buf = vim.fn.bufadd(dir .. "/" .. name)
      vim.fn.bufload(buf)
      bufs[#bufs + 1] = buf
      return buf
    end
    local function edit(buf)
      api.nvim_buf_set_lines(buf, 0, -1, false, { "unsaved" })
    end
    local function run(names, mode, during, lang)
      said, sent = {}, {}
      local picked = {}
      for i, name in ipairs(names) do
        picked[i] = { rel = name, abs = dir .. "/" .. name }
      end
      local done = false
      files.process(
        {
          translate = function(lines, _, _, _, cb)
            sent[#sent + 1] = lines[1]
            if during then
              during(lines[1])
            end
            cb(true, { "T:" .. lines[1] })
          end,
        },
        picked,
        lang or "DE",
        mode,
        function()
          done = true
        end
      )
      H.ok(
        vim.wait(5000, function()
          return done
        end, 5),
        "the run ends"
      )
    end
    local function text(name)
      return H.read(dir .. "/" .. name)
    end

    local ok, err = pcall(function()
      for _, name in ipairs({ "a.md", "a.md.bak", "b.md", "c.md", "d.md" }) do
        put(name)
      end
      edit(open("a.md.bak")) -- `bufnr("…/a.md")` would answer with this one
      edit(open("b.md"))
      local c = open("c.md")
      open("d.md") -- open, but nothing unsaved

      run({ "a.md", "b.md", "c.md", "d.md" }, "replace", function(line)
        if line == "c.md" then
          edit(c)
        end
      end)
      H.eq(text("a.md"), "T:a.md", "only the backup has unsaved changes: replaced")
      H.eq(text("b.md"), "b.md", "unsaved changes: kept")
      H.eq(text("c.md"), "c.md", "changed while the engine worked: kept")
      H.eq(text("d.md"), "T:d.md", "an open buffer without changes: replaced")
      H.eq(table.concat(sent, ","), "a.md,c.md,d.md", "b.md is not even sent")
      local last = said[#said]
      H.contains(last, "b.md, c.md", "both are named at the end, in one message")
      H.excludes(last, "a.md", "and no other")

      run({ "b.md" }, "suffix")
      H.eq(text("b.DE.md"), "T:b.md", "suffix does not touch the file: translated")

      -- suffix: the sibling is the file that is written (no list of agreed files, as with force)
      for _, name in ipairs({ "a.XX.md", "c.XX.md", "d.XX.md" }) do
        put(name)
      end
      edit(open("a.XX.md"))
      local sibling = open("c.XX.md")
      open("d.XX.md")
      for _, name in ipairs({ "a.md", "c.md", "d.md" }) do
        put(name)
      end
      run({ "a.md", "c.md", "d.md" }, "suffix", function(line)
        if line == "c.md" then
          edit(sibling)
        end
      end, "XX")
      H.eq(text("a.XX.md"), "a.XX.md", "suffix, unsaved changes: kept")
      H.eq(text("c.XX.md"), "c.XX.md", "suffix, changed while the engine worked: kept")
      H.eq(text("d.XX.md"), "T:d.md", "suffix, nothing unsaved: written")
      H.eq(table.concat(sent, ","), "c.md,d.md", "suffix: a.md is not even sent")
      H.contains(said[#said], "a.XX.md", "suffix: named at the end")
      H.contains(said[#said], "c.XX.md", "suffix: both of them")
      H.excludes(said[#said], "d.XX.md", "suffix: and no other")

      -- the same file under another name; Windows needs a privilege for links
      if vim.uv.fs_symlink(dir .. "/b.md", dir .. "/link.md") then
        run({ "link.md" }, "replace")
        H.eq(text("b.md"), "b.md", "a link to the file is left out, too")
        H.eq(#sent, 0, "and not sent")
      end
    end)

    vim.notify = real_notify
    for _, buf in ipairs(bufs) do
      pcall(api.nvim_buf_delete, buf, { force = true })
    end
    require("language.config").setup({})
    cleanup()
    if not ok then
      error(err, 0)
    end
  end)
end
