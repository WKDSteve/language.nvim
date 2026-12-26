-- TESTS/spell_live_debounce_spec.lua -- the delayed rescan of `language.spell.live`: changes close together end in one pass, and a pass that
-- is already queued does not run once the buffer is let go.
---@diagnostic disable: duplicate-set-field

---@param H table
return function(H)
  local config = require("language.config")
  config.setup({ spell = { live = true, scan_debounce_ms = 10 } })
  local live = require("language.spell.live")
  local should = live.should_scan
  live.should_scan = function()
    return true
  end

  local mod = require("language.spell.live")
  local real, real_schedule = mod.scan, vim.schedule
  local runs = 0
  mod.scan = function()
    runs = runs + 1
  end
  local buf = vim.api.nvim_create_buf(true, false)

  mod.on_change(buf)
  mod.on_change(buf)
  local ran = vim.wait(2000, function()
    return runs > 0
  end, 5)
  vim.wait(60)
  local first = runs

  -- hold what is scheduled: the delay has run out, the pass is queued and has not run yet
  local held = {}
  vim.schedule = function(fn)
    held[#held + 1] = fn
  end
  mod.on_change(buf)
  vim.wait(200)
  vim.schedule = real_schedule
  mod.detach(buf)
  for _, fn in ipairs(held) do
    fn()
  end
  local after = runs

  mod.scan = real
  live.should_scan = should
  config.setup({})
  vim.api.nvim_buf_delete(buf, { force = true })
  H.ok(ran, "a change is followed by a pass")
  H.eq(first, 1, "two changes, one pass")
  H.ok(#held > 0, "the pass was queued")
  H.eq(after, first, "nothing runs once the buffer is let go")
end
