-- TESTS/literal_walk_spec.lua — the translate and the spell walk: a folder called `$NAME` while that
-- variable is set is walked itself, not the folder the variable leads to. With a lib.nvim that has no
-- `fs.literal.dir` the walk still works.

return function(H)
  local eq = H.eq

  local function put(path, lines)
    vim.fn.mkdir(vim.fs.dirname(path, { expand_env = false }), "p")
    vim.fn.writefile(lines, path)
  end

  local files = require("language.translate.files")
  local native = require("language.spell.providers.native")
  require("language.config").setup({})

  local function seed(folder, side)
    put(folder .. "/sub/" .. side .. ".md", { "zzqqwrod" })
  end

  local function walk(folder)
    local got = {}
    for _, f in ipairs(files.gather(folder, { files = { extensions = { "md" }, max_kb = 512 } })) do
      got[#got + 1] = "translate:" .. f.rel
    end
    local issues
    native.scan_tree(
      { kind = "path", path = folder },
      require("language.config").get().spell,
      function(found)
        issues = found
      end
    )
    vim.wait(5000, function()
      return issues ~= nil
    end, 10)
    local seen = {}
    for _, issue in ipairs(issues or {}) do
      for _, value in pairs(issue) do
        local name = type(value) == "string" and value:match("([^/\\]+%.md)$")
        if name and not seen[name] then
          seen[name] = true
          got[#got + 1] = "spell:" .. name
        end
      end
    end
    table.sort(got)
    return table.concat(got, ",")
  end

  local expected = "spell:literal.md,translate:sub/literal.md"
  local plain_expected = "spell:plain.md,translate:sub/plain.md"

  local base = vim.fs.normalize(vim.fn.tempname(), { expand_env = false })
  local literal_dir, decoy, plain = base .. "/$LITWALK_SPEC", base .. "/decoy", base .. "/plain"
  local env, cwd = vim.env.LITWALK_SPEC, vim.uv.cwd()
  local MODULE = "lib.nvim.fs.literal"
  local loaded, preload = package.loaded[MODULE], package.preload[MODULE]
  vim.env.LITWALK_SPEC = "decoy"

  local ok, err = pcall(function()
    seed(literal_dir, "literal")
    seed(decoy, "decoy")
    seed(plain, "plain")
    eq(walk(literal_dir), expected, "a folder named $NAME is walked literally")

    -- a lib.nvim from before `dir`
    local older = vim.tbl_extend("force", {}, require(MODULE))
    older.dir = nil
    package.loaded[MODULE] = older
    eq(walk(plain), plain_expected, "an older lib.nvim: vim.fs.dir")

    -- no such module at all
    package.loaded[MODULE] = nil
    package.preload[MODULE] = function()
      error("module '" .. MODULE .. "' not found")
    end
    eq(walk(plain), plain_expected, "no lib.nvim.fs.literal: vim.fs.dir")
  end)

  package.loaded[MODULE], package.preload[MODULE] = loaded, preload
  vim.env.LITWALK_SPEC = env
  assert(vim.uv.chdir(cwd))
  vim.fn.delete(base, "rf")
  assert(ok, tostring(err))
end
