-- TESTS/translate_office_overwrite_spec.lua — an existing translated copy is replaced only after a question. The
-- archive tools are stand-ins; the last step, moving the finished copy into place, is the real one.

return function(H)
  local dir, cleanup = H.fixture("translate-office-overwrite")
  local zip = require("language.translate.office.zip")
  local job = require("language.util.job")
  local office = require("language.translate.office")
  local api = vim.api
  local saved = {
    inspect_file = zip.inspect_file,
    unpack = zip.unpack,
    run = job.run,
    confirm = vim.fn.confirm,
    uis = api.nvim_list_uis,
  }
  local cwd = vim.fn.getcwd()
  local part = "word/document.xml"
  local asked, answer, sent = {}, 1, 0
  local during ---@type fun()|nil  what happens while the engine works

  zip.inspect_file = function()
    return { { name = part, size = 10, dir = false } }
  end
  ---@diagnostic disable-next-line: duplicate-set-field
  zip.unpack = function(_, to, _, cb)
    vim.fn.mkdir(to .. "/word", "p")
    vim.fn.writefile({ "<w:p><w:r><w:t>hallo</w:t></w:r></w:p>" }, to .. "/" .. part)
    cb(true)
  end
  -- the packer: writes the archive it was told to write
  ---@diagnostic disable-next-line: duplicate-set-field
  job.run = function(argv, o)
    for _, arg in ipairs(argv) do
      if arg:find("%.part%.zip$") then
        vim.fn.writefile({ "new" }, arg)
      end
    end
    o.on_done(true, "", "")
    return { cancel = function() end }
  end
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.fn.confirm = function(question, _, default)
    asked[#asked + 1] = question
    H.eq(default, 2, "No is the default")
    return answer
  end
  api.nvim_list_uis = function()
    return { {} }
  end

  local copy = dir .. "/report.DE.docx"
  local function run(opts, path)
    asked, sent = {}, 0
    local got
    office.translate_file(
      path or dir .. "/report.docx",
      "DE",
      vim.tbl_extend("force", {
        cfg = {},
        tools = { pack = "zip", unpack = "unzip" },
        provider = {
          translate = function(_, _, _, _, cb)
            sent = sent + 1
            if during then
              during()
            end
            cb(true, { "hello" })
          end,
        },
      }, opts or {}),
      function(ok, res)
        got = { ok = ok, res = res }
      end
    )
    H.ok(
      vim.wait(5000, function()
        return got ~= nil
      end, 5),
      "the run ends"
    )
    return got
  end

  local ok, err = pcall(function()
    H.eq(run().ok, true, "a new copy is written")
    H.eq(#asked, 0, "without a question")
    H.eq(H.read(copy), "new", "in its place")

    -- No is 2, Esc is 0
    for _, no in ipairs({ 2, 0 }) do
      vim.fn.writefile({ "mine" }, copy)
      answer = no
      H.eq(run().res, "cancelled", "not agreed: " .. no)
      H.contains(asked[1], "report.DE.docx", "the question names the copy")
      H.eq(sent, 0, "it comes before the run: nothing went to the engine")
      H.eq(H.read(copy), "mine", "the copy is kept")
    end

    answer = 1
    H.eq(run().ok, true, "Yes")
    H.eq(H.read(copy), "new", "replaces it")

    vim.fn.writefile({ "mine" }, copy)
    H.eq(run({ force = true }).ok, true, "force")
    H.eq(#asked, 0, "does not ask")
    H.eq(H.read(copy), "new", "and replaces it")

    api.nvim_list_uis = function()
      return {}
    end
    vim.fn.writefile({ "mine" }, copy)
    local refused = run()
    H.eq(refused.ok, false, "headless: refused")
    H.contains(refused.res, "report.DE.docx", "headless: the message names the copy")
    H.contains(refused.res, "TranslateOffice!", "headless: and how to force it")
    H.eq(#asked + sent, 0, "headless: no question, no request")
    H.eq(H.read(copy), "mine", "headless: the copy is kept")

    vim.fn.delete(copy)
    during = function()
      vim.fn.writefile({ "appeared" }, copy)
    end
    H.eq(run().ok, false, "a copy that appeared meanwhile")
    H.eq(H.read(copy), "appeared", "is kept")
    H.eq(vim.fn.glob(dir .. "/*.part.zip"), "", "and no half archive is left")

    -- a relative path belongs to the working directory of the start
    vim.fn.delete(copy)
    vim.fn.mkdir(dir .. "/other", "p")
    vim.cmd.cd(vim.fn.fnameescape(dir))
    during = function()
      vim.cmd.cd("other")
    end
    H.eq(run(nil, "report.docx").ok, true, "a relative path")
    H.eq(vim.fn.filereadable(copy), 1, "the copy is next to the original")
  end)

  vim.cmd.cd(vim.fn.fnameescape(cwd))
  zip.inspect_file, zip.unpack, job.run = saved.inspect_file, saved.unpack, saved.run
  vim.fn.confirm, api.nvim_list_uis = saved.confirm, saved.uis
  cleanup()
  if not ok then
    error(err, 0)
  end
end
