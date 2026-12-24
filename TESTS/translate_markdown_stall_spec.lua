-- TESTS/translate_markdown_stall_spec.lua -- translate_markdown never blocks the event loop for long: thousands of
-- headings, one text many times over, one very long line. The mixed document and the table are in
-- translate_markdown_slice_spec; two files, because a spec file is stopped after 60 s, and beside other busy
-- processes this work took ten times as long.
-- No network, no curl.

return function(H)
  local md = require("language.translate.markdown")
  local helpers = dofile(vim.fn.getcwd() .. "/TESTS/markdown_helpers.lua")
  local run, fake = helpers.run, helpers.fake
  local stall = dofile(vim.fn.getcwd() .. "/TESTS/markdown_stall_helpers.lua")(H)
  local deq, summary, best_of_two, stall_free =
    stall.deq, stall.summary, stall.best_of_two, stall.stall_free
  local cfg = { markdown = { disk_cache = false } }

  md.cache._reset()

  -- 5 000 headings (the anchor map has to look at each of them) and one text 10 000 times
  -- (one cache entry stands for 10 000 units). A quarter of the size of the first version of this spec on
  -- purpose, so the file stays well inside the time a spec file may take (figures: docs/FEATURES/
  -- TRANSLATE.md, "Specs"). What a smaller document can no longer show in time is pinned by
  -- counting the ticks (translate_markdown_slice_sites_spec).
  local HEADINGS, SAME = {}, {}
  for i = 1, 5000 do
    HEADINGS[#HEADINGS + 1] = "## Abschnitt " .. i
    HEADINGS[#HEADINGS + 1] = ""
  end
  for i = 1, 10000 do
    SAME[i] = "- the same list item text with more words"
  end

  stall_free("5 000 headings", HEADINGS, { "async engine", "cache_only" })
  -- (with a progress callback: every finished block is rendered for it)
  stall_free(
    "one text 10 000 times",
    SAME,
    { "async engine", "cache pass" },
    { on_unit = function() end }
  )

  -- ONE unit of half a megabyte: the loops inside it give way (mask, check, normalize, unmask, reflow) ------------
  do
    local piece = "Wort `code` und [Link](https://e.x/a) &amp; <b>fett</b> https://e.x/p mehr"
      .. " {#id} ![b](i.png) Text x@y.de www.z.de/q "
    local BIG_LINE = piece:rep(math.ceil(5e5 / #piece))
    local doc = { "# Titel", "", BIG_LINE, "", "Ein kurzer Absatz danach.", "", "- und ein Punkt" }
    -- (an engine that costs nothing: what is measured is the work of the plugin, not of a fake that
    -- runs a `gsub` over all of it inside `translate`)
    local function ident(l)
      return l
    end
    local base = summary(doc, { provider = fake(ident, { sync = true }), slice_ms = 1e9 })
    H.ok(base.ok, "one line of half a megabyte: the unsliced reference run")
    H.eq(base.res[3], BIG_LINE, "and it comes back as the engine said")
    for _, mode in ipairs({ "sync engine", "async engine", "cache_only" }) do
      local label = "one line of half a megabyte, " .. mode
      local cached = mode == "cache_only"
      if cached then
        md.cache._reset()
        local w = run(doc, { provider = fake(ident, { sync = true }), cache = true, cfg = cfg })
        H.ok(w.ok, label .. ": warming the cache")
      end
      local events
      local r, worst, limit = best_of_two(doc, function()
        events = {}
        return {
          target = "EN",
          cache = cached,
          cache_only = cached,
          cfg = cfg,
          provider = cached
              and fake(function()
                error("a cached unit must not be sent again")
              end, { sync = true })
            or fake(
              ident,
              { sync = mode == "sync engine", delay_ms = mode == "async engine" and 0 or nil }
            ),
          on_unit = function(ev)
            events[#events + 1] = ev
          end,
        }
      end)
      H.ok(r.ok, label .. ": " .. tostring(r.res))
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
      deq(r.res, base.res, label .. ": the unsliced result")
      H.eq(#events, 4, label .. ": one event for every block")
      for i, ev in ipairs(events) do
        H.eq(ev.done, i, label .. ": done counts in the order of the calls")
      end
      md.cache._reset()
    end
  end
end
