-- TESTS/translate_late_window_spec.lua -- the engine (or the language picker) answers later: the translation goes to
-- the place it was asked for, wherever the user and the text are by then, and is never lost. The engine is a
-- stand-in that answers when the case says so.

return function(H)
  local api = vim.api

  local answer, notes, asked_win, other_win, other_buf
  local real_notify = vim.notify

  ---@param buf integer
  ---@return string
  local function text(buf)
    return table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), "|")
  end

  ---@param lines string[]
  ---@return integer
  local function buffer(lines)
    local buf = api.nvim_create_buf(true, false)
    api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    return buf
  end

  ---A window that shows `buf`, in which the user asks.
  ---@param buf integer
  local function ask_in(buf)
    vim.cmd("split")
    asked_win = api.nvim_get_current_win()
    api.nvim_win_set_buf(asked_win, buf)
  end

  ---The user goes on in another window.
  local function leave()
    vim.cmd("split")
    other_win, other_buf = api.nvim_get_current_win(), buffer({ "a", "b", "c" })
    api.nvim_win_set_buf(other_win, other_buf)
    api.nvim_win_set_cursor(other_win, { 2, 0 })
  end

  ---@param what string
  local function undisturbed(what)
    H.eq(api.nvim_get_current_win(), other_win, what .. ": the focus stays")
    H.eq(
      api.nvim_win_get_buf(other_win),
      other_buf,
      what .. ": the visited window keeps its buffer"
    )
    H.eq(text(other_buf), "a|b|c", what .. ": which is untouched")
    H.eq(api.nvim_win_get_cursor(other_win)[1], 2, what .. ": and its cursor")
  end

  ---The buffer the last message names.
  ---@param what string
  ---@return integer
  local function named_buffer(what)
    local nr = tonumber((notes[#notes] or ""):match(":buffer (%d+)"))
    H.ok(nr ~= nil, what .. ": the user is told the buffer: " .. vim.inspect(notes))
    ---@cast nr integer
    H.eq(#vim.fn.win_findbuf(nr), 0, what .. ": which is in no window")
    return nr
  end

  local stubs = {
    ["language.translate.providers.registry"] = {
      resolve = function()
        return {
          translate = function(lines, _, _, _, cb)
            local before = answer
            answer = function()
              if before then
                before()
              end
              cb(
                true,
                vim.tbl_map(function(line)
                  return line:upper()
                end, lines)
              )
            end
          end,
        }
      end,
    },
    ["language.translate.history"] = { record = function() end },
  }

  ---@param body fun(translate: table)
  local function case(body)
    H.tracked(function()
      answer, notes = nil, {}
      ---@diagnostic disable-next-line: duplicate-set-field
      vim.notify = function(msg)
        notes[#notes + 1] = tostring(msg)
      end
      body(require("language.translate"))
    end)
  end

  local saved = {}
  local reload = { "language.translate", "language.translate.files", "language.translate.motion" }
  for name, stub in pairs(stubs) do
    saved[name] = package.loaded[name] or false
    package.loaded[name] = stub
  end
  for _, name in ipairs(reload) do
    saved[name] = package.loaded[name] or false
    package.loaded[name] = nil
  end

  local passed, err = pcall(function()
    -- ---------------------------------------------------- replace and insert: the text that was asked for
    -- "same" stands twice, so its old line number holds the same text after a line was added above.
    local entries = {
      lines = function(translate, buf, mode)
        translate.run("FR", {
          output = mode,
          scope = { kind = "selection", bufnr = buf, range = { s = 3, e = 3 } },
        })
      end,
      region = function(translate, buf, mode)
        translate.run_region("FR", { bufnr = buf, sr = 2, sc = 0, er = 2, ec = 4, output = mode })
      end,
      nocode = function(translate, buf)
        translate.run("FR", {
          output = "replace",
          nocode = true,
          scope = { kind = "selection", bufnr = buf, range = { s = 3, e = 3 } },
        })
      end,
    }
    local ORIGINAL = { "one", "same", "same", "four" }
    for _, how in ipairs({ "lines", "region", "nocode" }) do
      for _, mode in ipairs(how == "nocode" and { "replace" } or { "replace", "insert" }) do
        local what = how .. " " .. mode
        local ask = entries[how]
        local result = mode == "replace" and "SAME" or "same|SAME"

        case(function(translate)
          local buf = buffer(ORIGINAL)
          ask_in(buf)
          ask(translate, buf, mode)
          leave()
          api.nvim_buf_set_lines(buf, 0, 0, false, { "new" })
          answer()
          H.eq(text(buf), "new|one|same|" .. result .. "|four", what .. " follows its text")
          undisturbed(what)
        end)

        case(function(translate)
          local buf = buffer(ORIGINAL)
          ask_in(buf)
          ask(translate, buf, mode)
          leave()
          api.nvim_buf_set_lines(buf, 2, 3, false, { "rewritten" })
          answer()
          H.eq(text(buf), "one|same|rewritten|four", what .. " leaves a changed line alone")
          H.eq(text(named_buffer(what)), "SAME", what .. ": the translation is kept")
          undisturbed(what .. ", changed")
        end)

        case(function(translate)
          local buf = buffer(ORIGINAL)
          ask_in(buf)
          ask(translate, buf, mode)
          leave()
          api.nvim_buf_delete(buf, { force = true })
          answer()
          H.eq(text(named_buffer(what)), "SAME", what .. ": kept without its buffer")
          undisturbed(what .. ", buffer gone")
        end)

        case(function(translate)
          local file = vim.fn.tempname() .. ".txt"
          vim.fn.writefile(ORIGINAL, file)
          local buf = vim.fn.bufadd(file)
          vim.fn.bufload(buf)
          ask_in(buf)
          ask(translate, buf, mode)
          leave()
          -- line 3 is another one now, with the same text
          vim.fn.writefile({ "zero", "one", "same", "same", "four" }, file)
          api.nvim_win_call(asked_win, function()
            vim.cmd("silent edit!")
          end)
          answer()
          H.eq(text(buf), "zero|one|same|same|four", what .. " stays out of a file read again")
          H.eq(text(named_buffer(what)), "SAME", what .. ": read again, kept")
          undisturbed(what .. ", read again")
          api.nvim_buf_delete(buf, { force = true })
          vim.fn.delete(file)
        end)
      end
    end

    -- --nocode with one range changed: the whole translation, code included, is kept
    case(function(translate)
      local buf = buffer({ "intro", "alpha", "", "```", "code()", "```", "", "omega" })
      ask_in(buf)
      translate.run("FR", {
        output = "replace",
        nocode = true,
        scope = { kind = "selection", bufnr = buf, range = { s = 2, e = 8 } },
      })
      leave()
      api.nvim_buf_set_lines(buf, 7, 8, false, { "omega!" })
      answer()
      H.eq(text(buf), "intro|alpha||```|code()|```||omega!", "nocode: all ranges or none")
      H.eq(
        text(named_buffer("nocode")),
        "ALPHA||```|code()|```||OMEGA",
        "nocode: the translation is kept with the code in it"
      )
    end)

    -- ---------------------------------------------------- a new buffer: in the window that was asked in, or beside it
    for _, layout in ipairs({ "buffer", "split", "vsplit", "tab" }) do
      local function ask(translate, how)
        local buf = buffer(ORIGINAL)
        ask_in(buf)
        entries[how](translate, buf, layout)
        return buf
      end
      for _, how in ipairs({ "lines", "region" }) do
        local what = how .. " " .. layout

        case(function(translate)
          local buf = ask(translate, how)
          leave()
          local wins, tabs = #api.nvim_list_wins(), #api.nvim_list_tabpages()
          answer()
          undisturbed(what)
          H.eq(#api.nvim_list_tabpages(), tabs + (layout == "tab" and 1 or 0), what .. ": tabs")
          H.eq(#api.nvim_list_wins(), wins + (layout == "buffer" and 0 or 1), what .. ": windows")
          if layout == "buffer" then
            H.eq(text(api.nvim_win_get_buf(asked_win)), "SAME", what .. ": where it was asked for")
          else
            H.eq(api.nvim_win_get_buf(asked_win), buf, what .. ": the source stays beside it")
          end
        end)

        case(function(translate)
          ask(translate, how)
          leave()
          api.nvim_win_close(asked_win, true)
          answer()
          undisturbed(what .. ", window closed")
          H.eq(text(named_buffer(what)), "SAME", what .. ": the translation waits in a buffer")
        end)

        case(function(translate)
          ask(translate, how)
          answer()
          H.eq(text(0), "SAME", what .. ": who stayed gets it, with the focus")
          H.eq(#notes, 0, what .. ": and no message")
        end)
      end
    end
    case(function(translate)
      local buf = buffer(ORIGINAL)
      ask_in(buf)
      entries.lines(translate, buf, "buffer")
      leave()
      local later = buffer({ "opened later" })
      api.nvim_win_set_buf(asked_win, later)
      answer()
      H.eq(api.nvim_win_get_buf(asked_win), later, "buffer: what the window shows by now stays")
      H.eq(text(named_buffer("buffer")), "SAME", "buffer: the translation waits")
    end)

    -- ---------------------------------------------------- the language picker of the operator and the visual keys
    local real_kit = package.loaded["ui.kit"]
    local kit_ok, kit_err = pcall(function()
      local pick ---@type table
      package.loaded["ui.kit"] = {
        select = function(opts)
          pick = opts
        end,
      }
      for _, motion_type in ipairs({ "line", "char" }) do
        local function ask_language(buf)
          ask_in(buf)
          api.nvim_buf_set_mark(buf, "[", 3, 0, {})
          api.nvim_buf_set_mark(buf, "]", 3, 3, {})
          require("language.translate.motion").operator(motion_type)
          leave()
        end
        local what = "picker, " .. motion_type

        case(function()
          local buf = buffer({ "one", "two", "same", "four" })
          ask_language(buf)
          api.nvim_buf_set_lines(buf, 0, 0, false, { "new" })
          pick.on_select("FR")
          answer()
          H.eq(text(buf), "new|one|two|SAME|four", what .. ": the text it was typed on")
          undisturbed(what)
        end)

        case(function()
          local buf = buffer({ "one", "two", "same", "four" })
          ask_language(buf)
          api.nvim_buf_set_lines(buf, 2, 3, false, {})
          pick.on_select("FR")
          H.eq(answer, nil, what .. ": nothing is sent when the text is gone")
          H.contains(notes[#notes] or "", "Nothing translated", what .. ": and that is said")
          H.eq(text(buf), "one|two|four", what .. ": nor written")
        end)

        case(function()
          local buf = buffer({ "one", "two", "same", "four" })
          ask_language(buf)
          pick.on_cancel()
          local ns = api.nvim_get_namespaces()["lib.nvim.buffer.hold"]
          H.eq(#api.nvim_buf_get_extmarks(buf, ns, 0, -1, {}), 0, what .. ": cancelled, no mark")
        end)
      end
    end)
    package.loaded["ui.kit"] = real_kit
    H.ok(kit_ok, tostring(kit_err))

    -- ---------------------------------------------------- files as buffers: the first one is shown
    do
      local dir = vim.fn.tempname()
      vim.fn.mkdir(dir, "p")
      vim.fn.writefile({ "same" }, dir .. "/note.md")
      local function ask()
        local buf = buffer(ORIGINAL)
        ask_in(buf)
        require("language.translate.files").run(
          "FR",
          { file = dir .. "/note.md", mode = "buffers" }
        )
        return buf
      end
      local function settle()
        answer()
        -- the next step, which ends the run, is scheduled
        vim.wait(50, function()
          return false
        end, 5)
      end

      case(function()
        ask()
        leave()
        settle()
        undisturbed("files")
        H.eq(text(api.nvim_win_get_buf(asked_win)), "SAME", "files: shown where it was asked for")
      end)

      case(function()
        ask()
        leave()
        api.nvim_win_close(asked_win, true)
        settle()
        undisturbed("files, window closed")
        local told = table.concat(notes, "\n")
        local nr = tonumber(told:match(":buffer (%d+)"))
        H.ok(nr ~= nil, "files: the user is told the buffer: " .. told)
        ---@cast nr integer
        H.eq(text(nr), "SAME", "files: which holds the translation")
      end)

      case(function()
        ask()
        settle()
        H.eq(text(0), "SAME", "files: who stayed gets it, with the focus")
      end)
      vim.fn.delete(dir, "rf")
    end

    -- a run that is superseded leaves no marks behind
    case(function(translate)
      local buf = buffer(ORIGINAL)
      ask_in(buf)
      entries.lines(translate, buf, "replace")
      entries.lines(translate, buf, "replace")
      answer()
      local ns = api.nvim_get_namespaces()["lib.nvim.buffer.hold"]
      H.eq(#api.nvim_buf_get_extmarks(buf, ns, 0, -1, {}), 0, "no mark is left")
    end)
  end)

  vim.notify = real_notify
  for name, module in pairs(saved) do
    package.loaded[name] = module or nil
  end
  if not passed then
    error(err, 0)
  end
end
