-- TESTS/job_kill_spec.lua — language.util.job: a process that ignores SIGTERM is killed, after a timeout and after a
-- cancel; one that ends in time is not signalled again.

return function(H)
  local job = require("language.util.job")
  local system, grace = vim.system, job.KILL_AFTER_MS
  local signals, obeys = {}, false
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.system = function(_, _, on_exit)
    return {
      kill = function(_, signal)
        signals[#signals + 1] = signal
        if obeys then
          on_exit({ code = 0, signal = 15, stdout = "", stderr = "" })
        end
      end,
    }
  end
  job.KILL_AFTER_MS = 20
  local seen, answer = {}, nil
  local function wait_for(count)
    vim.wait(1000, function()
      return #signals >= count
    end, 5)
    vim.wait(60)
    local got = table.concat(signals, " ")
    signals = {}
    return got
  end
  local ok, err = pcall(function()
    job.run({ "trans" }, {
      timeout_ms = 10,
      on_done = function(_, _, why)
        answer = why
      end,
    })
    seen.timeout = wait_for(2)
    job.run({ "trans" }, {}).cancel()
    seen.cancel = wait_for(2)
    obeys = true
    job.run({ "trans" }, {}).cancel()
    seen.obeys = wait_for(1)
  end)
  vim.system, job.KILL_AFTER_MS = system, grace
  H.ok(ok, tostring(err))
  H.eq(seen.timeout, "sigterm sigkill", "after a timeout")
  H.eq(answer, "timeout", "which is reported at once")
  H.eq(seen.cancel, "sigterm sigkill", "after a cancel")
  H.eq(seen.obeys, "sigterm", "a process that ends is left alone")
end
