-- TESTS/collect_superseded_progress_spec.lua — a cwd/path scan that a second one supersedes closes its progress
-- display: its callback, which would, never runs.

return function(H)
  H.tracked(function()
    local dir, cleanup = H.fixture("superseded-progress")
    for i = 1, 45 do -- more than two slices of the walk
      vim.fn.writefile({ "zzqxa" }, ("%s/f%d.md"):format(dir, i))
    end
    local progress = require("lib.nvim.progress")
    local create = progress.create
    local opened, finished = 0, {}
    ---@diagnostic disable-next-line: duplicate-set-field
    progress.create = function()
      opened = opened + 1
      local n = opened
      return {
        update = function() end,
        finish = function()
          finished[n] = (finished[n] or 0) + 1
        end,
      }
    end
    local collect = require("language.spell.core.collect")
    local scope = { kind = "path", path = dir }
    local answers = {}
    local function scan(name, cfg)
      collect.gather(scope, cfg, function()
        answers[#answers + 1] = name
      end)
    end
    local function settle(n)
      vim.wait(2000, function()
        return #answers >= n
      end)
    end
    local ok, err = pcall(function()
      local native = { providers = { cwd = { "native" } } }
      scan("a", native)
      scan("b", native)
      settle(1)
      H.eq(table.concat(answers, " "), "b", "only the second scan answers")
      H.eq(opened, 2, "each had a display")
      H.eq(finished[1], 1, "the one of the superseded scan is closed, once")
      H.eq(finished[2], 1, "and that of the second")
      scan("c", native)
      settle(2)
      H.eq(finished[2], 1, "a scan that is through is not closed again by the next")
    end)
    progress.create = create
    cleanup()
    H.ok(ok, tostring(err))
  end)
end
