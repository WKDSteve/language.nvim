-- TESTS/planted_program_spec.lua — a program this plugin starts is never a file of the current folder, which Windows
-- looks at before $PATH: every start asks `lib.nvim.cross.executable`. Nothing is started; that module, `vim.system`
-- and `jobstart` are stand-ins, so this runs on every system.

return function(H)
  local LIB = "lib.nvim.cross.executable"
  local real_lib = require(LIB)
  local real = {
    system = vim.system,
    jobstart = vim.fn.jobstart,
    has = vim.fn.has,
    executable = vim.fn.executable,
  }

  ---@param programs table<string, string>  name -> what $PATH has for it
  ---@param fn fun(started: string[][])  gets every argv handed to the system
  local function with(programs, fn)
    local started = {}
    local function program(name)
      return name:find("[/\\]") and name or programs[name]
    end
    package.loaded[LIB] = setmetatable({
      program = program,
      argv = function(argv)
        return vim.list_extend({ program(argv[1]) or ("X:/nowhere/" .. argv[1]) }, argv, 2)
      end,
    }, { __index = real_lib })
    vim.fn.has = function(what)
      return what == "win32" and 1 or real.has(what)
    end
    vim.system = function(argv)
      started[#started + 1] = argv
      return {
        kill = function() end,
        wait = function()
          return { code = 0, signal = 0, stdout = "bsdtar 3.7", stderr = "" }
        end,
      }
    end
    vim.fn.jobstart = function(argv)
      started[#started + 1] = argv
      return 1
    end
    vim.fn.executable = function(name)
      return programs[name] and 1 or 0
    end
    local ok, err = pcall(fn, started)
    package.loaded[LIB] = real_lib
    vim.system = real.system
    vim.fn.has, vim.fn.jobstart, vim.fn.executable = real.has, real.jobstart, real.executable
    if not ok then
      error(err, 0)
    end
  end

  -- the checkers and translators: all of them go through `util.job`
  local job = require("language.util.job")
  with(
    { typos = "P:/typos.exe", cspell = "P:/cspell.cmd", ["cmd.exe"] = "S:/cmd.exe" },
    function(started)
      job.run({ "typos", "a.txt" }, {})
      H.eq(table.concat(started[1], "|"), "P:/typos.exe|a.txt", "a program starts by its path")
      job.run({ "cspell", "a.txt" }, {})
      H.eq(
        table.concat(started[2], "|"),
        "S:/cmd.exe|/c|P:/cspell.cmd|a.txt",
        "a script by its path, and cmd.exe too"
      )
      job.run({ "missing" }, {})
      H.eq(started[3][1], "X:/nowhere/missing", "a name that $PATH does not have is not handed on")
    end
  )

  -- the microphone
  with({ ffmpeg = "P:/ffmpeg.exe" }, function(started)
    require("language.dictate.recorder").start(
      "a.wav",
      { ffmpeg = "ffmpeg", max_seconds = 1 },
      function() end
    )
    H.eq(started[1][1], "P:/ffmpeg.exe", "ffmpeg starts by its path")
  end)

  -- the probe of tar
  local zip = require("language.translate.office.zip")
  zip._forget_tar()
  with({ tar = "P:/tar.exe" }, function(started)
    zip.tools()
    local tar = vim.tbl_filter(function(argv)
      return argv[2] == "--version"
    end, started)
    H.eq(#tar, 1, "tar is asked once")
    H.eq(tar[1][1], "P:/tar.exe", "by its path")
  end)
  zip._forget_tar()

  -- a program that is only in the current folder is not installed, though `executable()` says so
  local function answers()
    local out = {}
    for _, name in ipairs({ "typos", "codespell", "cspell", "cspell_server" }) do
      out[name] = require("language.spell.providers." .. name).available()
    end
    for _, name in ipairs({ "google", "shell" }) do
      out[name] = require("language.translate.providers." .. name).available()
    end
    out.zip = zip.tools().pack ~= nil
    return out
  end
  local installed
  package.loaded[LIB] = setmetatable({
    installed = function()
      return installed
    end,
  }, { __index = real_lib })
  vim.fn.executable = function()
    return 1
  end
  vim.system = function()
    return {
      wait = function()
        return { code = 0, signal = 0, stdout = "bsdtar 3.7", stderr = "" }
      end,
    }
  end
  local ok, err = pcall(function()
    for _, value in ipairs({ true, false }) do
      installed = value
      for name, got in pairs(answers()) do
        H.eq(
          got,
          value,
          ("%s, with a program that is %sinstalled"):format(name, value and "" or "not ")
        )
      end
    end
  end)
  package.loaded[LIB] = real_lib
  vim.fn.executable, vim.system = real.executable, real.system
  zip._forget_tar()
  assert(ok, err)

  -- The start of the cspell sidecar needs a whole installation around it, so its line is read.
  local source = debug.getinfo(job.run, "S").source:sub(2):gsub("util[/\\]job[/\\]init%.lua$", "")
  local sidecar = table.concat(vim.fn.readfile(source .. "spell/providers/cspell_server.lua"), "\n")
  H.contains(
    sidecar,
    'fn.jobstart(require("language.util.start_argv")({ "node"',
    "the sidecar asks as well"
  )
end
