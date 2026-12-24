-- TESTS/markdown_stall_helpers.lua -- shared by translate_markdown_slice_spec and translate_markdown_stall_spec (not a
-- spec itself): the documents, the longest time translate_markdown keeps the event loop, and its limit.

---@param H table  -- the harness of the spec
---@return table
return function(H)
  local md = require("language.translate.markdown")
  local slice = require("language.translate.markdown.slice")
  local helpers = dofile(vim.fn.getcwd() .. "/TESTS/markdown_helpers.lua")
  local run, fake = helpers.run, helpers.fake
  local uv = vim.uv or vim.loop
  local cfg = { markdown = { disk_cache = false } }

  ---Deep equality (`H.eq` compares by identity).
  ---@param a any
  ---@param b any
  ---@param msg string
  local function deq(a, b, msg)
    if not vim.deep_equal(a, b) then
      error(("FAIL %s: expected %s, got %s"):format(msg, vim.inspect(b), vim.inspect(a)), 2)
    end
  end

  --- A deterministic "translation": every long word reversed (placeholders `{n}` stay).
  local function scramble(text)
    return (text:gsub("%a%a%a+", function(w)
      return w:reverse()
    end))
  end

  ---@param lines string[]
  ---@param opts table
  ---@return table
  local function summary(lines, opts)
    local events = {}
    local r = run(
      lines,
      vim.tbl_extend("force", {
        on_unit = function(ev)
          events[ev.first] = ev.status .. "|" .. ev.last .. "|" .. table.concat(ev.lines, "\n")
        end,
      }, opts)
    )
    local info = vim.deepcopy(r.info or {})
    local slices = info.slices
    info.ms, info.slices = nil, nil
    return { ok = r.ok, res = r.res, calls = r.calls, info = info, events = events, slices = slices }
  end

  ---A document of about `n` lines: paragraphs, lists, tables, fences, quotes, headings with links to
  ---each other.
  ---@param n integer
  ---@return string[]
  local function build(n)
    local out, i = {}, 0
    while #out < n do
      i = i + 1
      local k = i % 10
      if k == 0 then
        out[#out + 1] = "## Heading number " .. i
        out[#out + 1] = ""
      elseif k <= 3 then
        out[#out + 1] = ("Paragraph %d first line with `code` and [a link](https://example.com/%d)"):format(
          i,
          i
        )
        out[#out + 1] = "second line of paragraph " .. i .. " with more words in it"
        out[#out + 1] = ""
      elseif k <= 6 then
        out[#out + 1] = "- list item number "
          .. i
          .. " with some text and a [ref](#heading-number-"
          .. i
          .. ")"
      elseif k == 7 then
        out[#out + 1] = ""
        out[#out + 1] = "| col a | col b | col c |"
        out[#out + 1] = "| --- | --- | --- |"
        out[#out + 1] = "| cell " .. i .. " | cell two words | cell three |"
        out[#out + 1] = ""
      elseif k == 8 then
        out[#out + 1] = "```lua"
        out[#out + 1] = "local x = " .. i
        out[#out + 1] = "```"
      else
        out[#out + 1] = "> quote line " .. i .. " of the block"
        out[#out + 1] = ""
      end
    end
    return out
  end

  ---Translate `lines` and measure the longest time the event loop was not turned (a 1 ms timer).
  ---The time is the processor time this process used in between: a stall of the plugin is work, and
  ---what other busy processes take away from it is not. (On Windows `os.clock` is the wall clock.)
  ---@param lines string[]
  ---@param opts table
  ---@return { calls: integer, ok: boolean, res: any, info: table|nil, sync: boolean, handle: table }, number worst_ms
  local function measured(lines, opts)
    local worst, last = 0, os.clock()
    local timer = assert(uv.new_timer())
    timer:start(1, 1, function()
      local now = os.clock()
      worst = math.max(worst, now - last)
      last = now
    end)
    local r = { calls = 0, sync = false }
    local returned = false
    r.handle = md.translate_markdown(
      lines,
      vim.tbl_extend(
        "force",
        { target = "EN", cache = false, cfg = { markdown = { disk_cache = false } } },
        opts
      ),
      function(ok, res, info)
        r.calls = r.calls + 1
        r.ok, r.res, r.info = ok, res, info
        r.sync = r.sync or not returned
      end
    )
    returned = true
    last = os.clock()
    vim.wait(60000, function()
      return r.calls > 0
    end, 1)
    -- (the wait ends as soon as cb has run: a stall that ends with the last callback would
    -- otherwise never be seen by the timer)
    worst = math.max(worst, os.clock() - last)
    timer:stop()
    timer:close()
    return r, worst * 1000
  end

  local LIMIT_MS = 50

  ---The longest gap of the same 1 ms timer while the loop runs ideally sliced busy work (slices of
  ---`slice.BUDGET_MS`) for `ms`, with no code of the plugin involved. Every gap contains one such
  ---slice, so the value is one ideal slice plus timer granularity (about 15.6 ms on Windows) plus
  ---what the machine itself adds (a GC step; on Windows also a busy CI runner that deschedules the
  ---process): even an idle machine raises the limit by at least `slice.BUDGET_MS`.
  ---@param ms number
  ---@return number worst_ms
  local function machine_noise(ms)
    local worst, last = 0, os.clock()
    local timer = assert(uv.new_timer())
    timer:start(1, 1, function()
      local now = os.clock()
      worst = math.max(worst, now - last)
      last = now
    end)
    local stop_at = uv.hrtime() + ms * 1e6
    last = os.clock()
    vim.wait(ms + 5000, function()
      local slice_end = uv.hrtime() + slice.BUDGET_MS * 1e6
      while uv.hrtime() < slice_end do
      end
      return uv.hrtime() >= stop_at
    end, 1)
    worst = math.max(worst, os.clock() - last)
    timer:stop()
    timer:close()
    return worst * 1000
  end

  ---One measurement can be hit by something outside of the code (a GC step, a busy CI machine):
  ---the better of two runs counts. A real stall of 200 ms shows in both. When both are over
  ---LIMIT_MS, the limit grows by the worst gap of an ideally sliced loop right then (one slice
  ---plus granularity plus machine noise, see machine_noise; macOS CI once saw 63.8 / 54.7 ms in
  ---both runs, then nothing on the rerun): a slow runner is not a stall, a block of the whole
  ---document (hundreds of ms) still is.
  ---@param lines string[]
  ---@param make_opts fun(): table
  ---@return table r, number worst_ms, number limit_ms
  local function best_of_two(lines, make_opts)
    local r, w = measured(lines, make_opts())
    local limit = LIMIT_MS
    if w >= limit then
      local r2, w2 = measured(lines, make_opts())
      if w2 < w then
        r, w = r2, w2
      end
      if w >= limit then
        limit = LIMIT_MS + machine_noise(1000)
      end
    end
    return r, w, limit
  end

  ---@param what string
  ---@param lines string[]
  ---@param modes string[]
  ---@param extra? table  -- more options of every run
  local function stall_free(what, lines, modes, extra)
    local base = summary(lines, { provider = fake(scramble, { sync = true }), slice_ms = 1e9 })
    H.ok(base.ok, what .. ": the unsliced reference run")
    local warm = false
    for _, mode in ipairs(modes) do
      local cached = mode == "cache pass" or mode == "cache_only"
      if cached and not warm then
        md.cache._reset()
        local w =
          run(lines, { provider = fake(scramble, { sync = true }), cache = true, cfg = cfg })
        H.ok(w.ok, what .. ": warming the cache")
        warm = true
      end
      local label = what .. ", " .. mode
      local r, worst, limit = best_of_two(lines, function()
        return vim.tbl_extend("force", extra or {}, {
          target = "EN",
          cache = cached,
          cache_only = mode == "cache_only",
          cfg = cfg,
          provider = cached
              and fake(function()
                error("a cached unit must not be sent again")
              end, { sync = true })
            or (
              mode == "sync engine" and fake(scramble, { sync = true })
              or fake(scramble, {
                delay_ms = 0,
              })
            ),
        })
      end)
      H.ok(r.ok, label .. ": " .. tostring(r.res))
      H.falsy(r.sync, label .. ": cb never runs before translate_markdown has returned")
      H.eq(r.calls, 1, label .. ": cb exactly once")
      H.ok(
        worst < limit,
        ("%s: the event loop was blocked for %.1f ms at a time (limit %.1f ms)"):format(
          label,
          worst,
          limit
        )
      )
      H.ok(r.info.slices >= 10, label .. ": the work was handed back " .. r.info.slices .. " times")
      if cached then
        H.ok(r.info.cached > 0 and r.info.requests == 0, label .. ": answered from the cache")
      end
      H.eq(#r.res, #lines)
      deq(r.res, base.res, label .. ": the unsliced result")
    end
    md.cache._reset()
  end

  return {
    deq = deq,
    scramble = scramble,
    summary = summary,
    build = build,
    best_of_two = best_of_two,
    stall_free = stall_free,
  }
end
