---@module 'language.bindings.usrcmds'
---@brief Registers the top-level commands: :Spellcheck, :Translate,
---@brief :TranslateReplace — built via lib.nvim.bindings.usercmd.composer.
---@description
--- Each is its own composer verb with a `path = {}` root route (a flat
--- grammar, no subcommand word — same trick pdfport.nvim/replacer.nvim use).
--- `args`/`flags` are declared purely to drive `<Tab>` completion; dispatch
--- bypasses composer's own bound `ctx.args`/`ctx.flags` entirely and re-runs
--- the ORIGINAL token-scanning logic against `ctx.raw` (composer's untouched
--- nvim-callback opts — same `.args`/`.bang`/`.range`/`.line1`/`.line2` shape
--- as before this migration). Reason: the real grammar classifies tokens by
--- shape in any order (a scope word, `path=<p>`, `--flag[=value]`, or the
--- bare language code) rather than binding strict positional slots, and
--- :Translate's `--nocode`/`-nocode` dual-prefix + silent-drop-unknown-flag
--- leniency predate this migration — reproducing that from composer's own
--- ctx.args/ctx.flags would either lose the dual prefix or require a second,
--- redundant parser. See `docs/NOTES/.../language.nvim.md` in the nvim config
--- repo for the full design writeup (mirrors replacer.nvim's identical
--- ctx.raw-bypass technique, `lua/replacer/command.lua`).

local composer = require("lib.nvim.bindings.usercmd.composer")

require("language.config.@types")

local notify = require("lib.nvim.notify").create("[language.translate]")

local M = {}

local SPELL_LANGS = { "en", "de", "fr", "es", "it", "pt", "nl", "en,de" }
local SPELL_SCOPES = { "buffer", "visible", "cwd", "clear", "refresh" }
local TR_LANGS = { "EN", "DE", "FR", "ZH", "JA", "ES", "IT" }
local TR_SCOPES = { "cword", "selection", "buffer", "visible", "cwd" }
local TR_OUTPUT_MODES = {
  "popup",
  "replace",
  "buffer",
  "vsplit",
  "split",
  "tab",
  "insert",
  "clipboard",
  "notify",
}
local TR_FILES_MODES = { "suffix", "replace", "buffers" }

---@internal
---@param arglead string
---@param candidates string[]
---@return string[]
local function filter_prefix(arglead, candidates)
  local out = {}
  for _, c in ipairs(candidates) do
    if c:sub(1, #arglead) == arglead then
      out[#out + 1] = c
    end
  end
  return out
end

-- 1st positional for :Spellcheck.
composer.register_type("SPELL_LANG", {
  desc = "Spelling language as in 'spelllang', e.g. en or en,de",
  validate = function(raw)
    return true, raw, nil
  end,
  complete = function(arglead)
    return filter_prefix(arglead, SPELL_LANGS)
  end,
})

-- 2nd+ positional for :Spellcheck: scope words + directory completion
-- (skipped once the lead looks like a flag, matching the original guard).
composer.register_type("SPELL_SCOPE", {
  desc = "What to check: buffer, visible, cwd or path=<p>; or clear / refresh",
  validate = function(raw)
    return true, raw, nil
  end,
  complete = function(arglead)
    local out = filter_prefix(arglead, SPELL_SCOPES)
    if not arglead:match("^%-") then
      -- Names are literal there; a lib.nvim without the function offers no directories.
      local ok, complete_path = pcall(require, "lib.nvim.fs.complete_path")
      if ok then
        vim.list_extend(out, complete_path(arglead, "dir"))
      end
    end
    return out
  end,
})

-- 1st positional shared by :Translate / :TranslateReplace.
composer.register_type("TRANSLATE_LANG", {
  desc = "Target language code, e.g. EN or DE",
  validate = function(raw)
    return true, raw, nil
  end,
  complete = function(arglead)
    return filter_prefix(arglead, TR_LANGS)
  end,
})

-- 2nd+ positional shared by :Translate / :TranslateReplace. A path scope is a
-- file or a directory: dispatch_translate hands both to run_files (a
-- directory opens the picker, a file is translated directly).
composer.register_type("TRANSLATE_SCOPE", {
  desc = "What to translate: cword, selection, buffer, visible, cwd or path=<p>",
  validate = function(raw)
    return true, raw, nil
  end,
  complete = function(arglead)
    return filter_prefix(arglead, TR_SCOPES)
  end,
})

---@internal
---The words of a command line. `\ ` is a blank inside a word, as in Neovim's own commands; every other backslash is
---text (a Windows path).
---@param args string|nil
---@return string[]
local function words(args)
  local out = vim.split((args or ""):gsub("\\ ", "\0"), "%s+", { trimempty = true })
  for i, word in ipairs(out) do
    out[i] = word:gsub("%z", " ")
  end
  return out
end

---@internal
---Says that nothing takes `word`. After a path it is most likely the rest of a name with a blank.
---@param word string
---@param scope LanguageScope
---@return nil
local function refuse(word, scope)
  local hint = scope.kind == "path" and " (a blank in a path is written `\\ `)" or ""
  notify.error(("unrecognized argument: %s%s"):format(word, hint))
end

---@internal
---:Spellcheck [lang] [buffer|visible|cwd|path=<p>|clear|refresh]
---@param o table  composer's ctx.raw (same shape as the original nvim callback opts)
---@return nil
local function spellcheck_handler(o)
  local spell = require("language.spell")
  local tokens = words(o.args)

  -- Session control verbs take precedence.
  for _, t in ipairs(tokens) do
    if t == "clear" then
      return spell.clear()
    elseif t == "refresh" then
      return spell.refresh()
    elseif t == "path" or t == "path=" then
      -- not a language code: `spell.run` says what is missing
      return spell.run(nil, { kind = "path" })
    end
  end

  local scope, rest = require("language.scope").parse(tokens, {
    bufnr = vim.api.nvim_get_current_buf(),
    line1 = o.line1,
    line2 = o.line2,
    has_range = o.range and o.range > 0,
    default_kind = require("language.config").get().spell.default_scope,
  })
  if rest[2] then
    return refuse(rest[2], scope)
  end
  spell.run(rest[1], scope)
end

-- Shared body for :Translate / :TranslateReplace. `force_output` (and
-- `force_files_mode`) make :TranslateReplace always mutate, regardless of
-- `--output=`/`--files=` or the configured default.
---@internal
---@param o table
---@param force_output LanguageTranslateOutput|nil
---@param force_files_mode string|nil
---@return nil
local function dispatch_translate(o, force_output, force_files_mode)
  local tokens = words(o.args)

  local nocode = false
  local force = force_output ~= nil and o.bang or false
  local output = force_output
  local files_mode = force_files_mode
  local kept = {}
  for _, t in ipairs(tokens) do
    if t == "--nocode" or t == "-nocode" then
      nocode = true
    elseif t == "--force" then
      force = true
    elseif not force_output and t:match("^%-%-output=") then
      output = t:gsub("^%-%-output=", "")
    elseif not force_files_mode and t:match("^%-%-files=") then
      files_mode = t:gsub("^%-%-files=", "")
    elseif not t:match("^%-") then
      kept[#kept + 1] = t
    end
  end

  -- Bang → interactive window (:Translate! only; prefilled from a range).
  if o.bang and not force_output then
    local source_lines = nil
    if o.range and o.range > 0 then
      source_lines = vim.api.nvim_buf_get_lines(0, o.line1 - 1, o.line2, false)
    end
    require("language.translate.window").open({ target = kept[1], source_lines = source_lines })
    return
  end

  local scope, rest = require("language.scope").parse(kept, {
    bufnr = vim.api.nvim_get_current_buf(),
    line1 = o.line1,
    line2 = o.line2,
    has_range = o.range and o.range > 0,
  })

  -- `rest[1]` is the target language; anything past it is neither a
  -- recognized scope word nor the language, most likely a typo (e.g.
  -- "selction" for "selection") -- surfacing it as an error keeps a typo
  -- from silently falling through to the default (whole-buffer) scope.
  if rest[2] then
    return refuse(rest[2], scope)
  end

  -- cwd, path=<directory> → multi-file translation (pick files); path=<file>
  -- → that one file, no picker. Both write per translate.files.output /
  -- --files=<mode> / forced mode. A path that does not exist is reported.
  if scope.kind == "cwd" or scope.kind == "path" then
    local target, terr = require("language.translate.files").target(scope)
    if not target then
      notify.error(("Translate: %s"):format(terr))
      return
    end
    require("language.translate").run_files(
      rest[1],
      { dir = target.dir, file = target.file, mode = files_mode, force = force }
    )
    return
  end

  require("language.translate").run(rest[1], { nocode = nocode, output = output, scope = scope })
end

---Register the commands.
---@return nil
function M.setup()
  composer.verb("Spellcheck", {
    desc = "Spell/grammar review  [lang] [buffer|visible|cwd|path=<p>|clear|refresh]",
    range = true,
    routes = {
      {
        path = {},
        args = {
          { name = "lang", type = "SPELL_LANG", optional = true },
          { name = "scope", type = "SPELL_SCOPE", optional = true },
        },
        range = true,
        desc = "Spell/grammar review",
        run = function(ctx)
          spellcheck_handler(ctx.raw)
        end,
      },
    },
  })

  -- Default output is `translate.default_output` (popup: shows the result
  -- without touching the buffer). :Translate![lang] opens the interactive
  -- translation window instead.
  composer.verb("Translate", {
    desc = "Translate (popup by default)  <lang> [--nocode|--output=<m>|--files=<m>|--force] [cword|selection|buffer|visible|cwd|path=<p>]  (! = window)",
    bang = true,
    range = true,
    routes = {
      {
        path = {},
        args = {
          { name = "lang", type = "TRANSLATE_LANG", optional = true },
          { name = "scope", type = "TRANSLATE_SCOPE", optional = true },
        },
        flags = {
          {
            name = "nocode",
            bool = true,
            desc = "Skip code blocks and lines with inline code (output=replace, not cwd/path/cword)",
          },
          {
            name = "output",
            type = "STRING",
            enum = TR_OUTPUT_MODES,
            desc = "Where the translation goes (single text, not files)",
            enum_desc = {
              popup = "Read-only popup next to the cursor",
              replace = "Overwrite the source text in the buffer",
              buffer = "Open in a new buffer",
              vsplit = "Open in a new buffer, vertical split",
              split = "Open in a new buffer, horizontal split",
              tab = "Open in a new buffer, in a new tab",
              insert = "Insert below the source text",
              clipboard = "Copy to the clipboard",
              notify = "Show as a notification",
            },
          },
          {
            name = "files",
            type = "STRING",
            enum = TR_FILES_MODES,
            desc = "How translated files are written (cwd or path=<p> scope)",
            enum_desc = {
              suffix = "Write a sibling file name.<LANG>.ext",
              replace = "Overwrite each file in place, after asking",
              buffers = "Open each translation in a new buffer, no disk write",
            },
          },
          {
            name = "force",
            bool = true,
            desc = "Overwrite existing files without asking (cwd or path=<p> scope)",
          },
        },
        range = true,
        bang = true,
        desc = "Translate (popup by default; ! = interactive window)",
        run = function(ctx)
          dispatch_translate(ctx.raw, nil, nil)
        end,
      },
    },
  })

  -- A PowerPoint / Word file into a translated copy next to it (the original is never written).
  composer.verb("TranslateOffice", {
    quotes = true, -- a file name with blanks: :TranslateOffice "my deck.pptx" de
    strict = true, -- without the quotes the second word would be the language
    desc = "Translate a .pptx / .docx into a copy name.<lang>.ext next to it  <file> <lang>  (! = replace a copy unasked)",
    bang = true,
    routes = {
      {
        path = {},
        args = {
          { name = "file", type = "STRING", desc = "The .pptx or .docx file" },
          { name = "lang", type = "TRANSLATE_LANG" },
        },
        desc = "Translate an Office file",
        run = function(ctx)
          local literal = require("language.scope").is_literal(ctx.args.file)
          local file = vim.fs.normalize(ctx.args.file, { expand_env = not literal })
          local text = "translating " .. vim.fn.fnamemodify(file, ":t")
          local prog ---@type table|nil  nothing runs before a question is answered
          local ended = false
          require("language.translate.office").translate_file(file, ctx.args.lang, {
            force = ctx.bang,
            on_progress = function(done, total)
              if prog then
                prog:update({ text = text, current = done, total = total })
              end
            end,
          }, function(ok, res)
            ended = true
            local cancelled = res == "cancelled"
            if prog then
              prog:finish(ok and "written " .. res or cancelled and res or "failed")
            elseif ok or cancelled then
              notify.info(ok and "written " .. res or res)
            end
            if not ok and not cancelled then
              notify.error(res)
            end
          end)
          if not ended then
            prog = require("lib.nvim.progress").create({ title = "[language]" })
            prog:update({ text = text })
          end
        end,
      },
    },
  })

  composer.verb("Dictate", {
    desc = "Speak into the buffer: start, then end and insert  [plain|ai]  (! = give up)",
    bang = true,
    routes = {
      {
        path = {},
        args = {
          {
            name = "mode",
            type = "STRING",
            enum = { "plain", "ai" },
            optional = true,
            desc = "plain: as it was said; ai: ai.nvim makes written text of it (counts at the start)",
          },
        },
        bang = true,
        desc = "Start a dictation, or end it and insert the text",
        run = function(ctx)
          if ctx.bang then
            return require("language.dictate").cancel()
          end
          local mode = ctx.args.mode
          local ai = nil
          if mode then
            ai = mode == "ai"
          end
          require("language.dictate").toggle({ ai = ai })
        end,
      },
    },
  })

  -- Always mutates: replaces the source range/file(s) in place (the old
  -- `:TranslateReplace` behavior). No `--output=`/`--files=` — its whole
  -- purpose is to replace.
  composer.verb("TranslateReplace", {
    desc = "Translate and replace in place  <lang> [--nocode] [selection|buffer|visible|cwd|path=<p>]  (! = files unasked)",
    bang = true,
    range = true,
    routes = {
      {
        path = {},
        args = {
          { name = "lang", type = "TRANSLATE_LANG", optional = true },
          { name = "scope", type = "TRANSLATE_SCOPE", optional = true },
        },
        flags = {
          {
            name = "nocode",
            bool = true,
            desc = "Skip code blocks and lines with inline code (not for cword, cwd, path=<p>)",
          },
        },
        range = true,
        desc = "Translate and replace in place",
        run = function(ctx)
          dispatch_translate(ctx.raw, "replace", "replace")
        end,
      },
    },
  })
end

return M
