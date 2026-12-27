---@module 'language.util.dir'
--- Directory walk for a real folder name.

--- `vim.fs.dir` that reads `$NAME` and `~` in `path` as ordinary characters (lib.nvim);
--- an older lib.nvim has no such function, then it is `vim.fs.dir` itself.
---@param path string
---@param opts? table
---@return fun(): string?, string?
return function(path, opts)
  local ok, literal = pcall(require, "lib.nvim.fs.literal")
  if ok and type(literal) == "table" and type(literal.dir) == "function" then
    return literal.dir(path, opts)
  end
  return vim.fs.dir(path, opts)
end
