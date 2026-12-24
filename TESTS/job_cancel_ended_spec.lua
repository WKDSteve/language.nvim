-- TESTS/job_cancel_ended_spec.lua — language.util.job: a job cancelled after its process has ended, but before its
-- answer was delivered, stays silent. A new run cancels the one before it: without this the old answer still arrived
-- next to the new one.

return function(H)
  local job = require("language.util.job")
  local system = vim.system
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.system = function(_, _, on_exit)
    on_exit({ code = 0, signal = 0, stdout = "old answer", stderr = "" })
    return { kill = function() end }
  end
  local calls = {}
  local ok, err = pcall(function()
    local old = job.run({ "trans" }, {
      on_done = function(_, out)
        calls[#calls + 1] = "cancelled: " .. out
      end,
    })
    old.cancel()
    job.run({ "trans" }, {
      on_done = function(_, out)
        calls[#calls + 1] = "kept: " .. out
      end,
    })
    vim.wait(1000, function()
      return calls[#calls] == "kept: old answer"
    end)
  end)
  vim.system = system
  H.ok(ok, tostring(err))
  H.eq(
    table.concat(calls, " | "),
    "kept: old answer",
    "only the job that was not cancelled answers"
  )
end
