---@module 'language.util.installed'
--- Whether a program can be started by its name, the question that goes with `language.util.start_argv`.
---
--- `executable()` says yes on Windows for a file of the current folder, which is never started: a cloned project with a
--- `typos.cmd` would have the checker on, and every run of it fail. With a lib.nvim that cannot tell the two apart it is
--- `executable()`.

---@param name string
---@return boolean
return function(name)
  local ok, executable = pcall(require, "lib.nvim.cross.executable")
  if ok and type(executable.installed) == "function" then
    return executable.installed(name)
  end
  return vim.fn.executable(name) == 1
end
