---@module 'language.health'
---@brief `:checkhealth language` — reports dependencies and provider availability.
local M = {}

local ok_s = vim.health.ok or vim.health.report_ok
local warn_s = vim.health.warn or vim.health.report_warn
local err_s = vim.health.error or vim.health.report_error
local info_s = vim.health.info or vim.health.report_info
local start_s = vim.health.start or vim.health.report_start

---@internal
---@param bin string
---@return boolean
local function exe(bin)
  return require("language.util.installed")(bin)
end

---@internal
---Reports Neovim version and native spell-check availability.
---@return nil
local function check_neovim()
  start_s("Neovim")
  local v = vim.version()
  if v.major > 0 or v.minor >= 11 then
    ok_s(string.format("Neovim %d.%d.%d (>= 0.11 required)", v.major, v.minor, v.patch))
  else
    err_s(
      string.format("Neovim %d.%d.%d — language.nvim requires 0.11+", v.major, v.minor, v.patch),
      { "Upgrade Neovim to 0.11+" }
    )
  end
  if type(vim.spell) == "table" and type(vim.spell.check) == "function" then
    ok_s("vim.spell.check available (native spell provider)")
  else
    err_s("vim.spell.check missing — native spell provider unavailable", {
      "Upgrade Neovim — vim.spell.check is the native spell backend",
    })
  end
end

---@internal
---Reports whether lib.nvim and its usercmd composer are installed.
---@return nil
local function check_lib()
  start_s("lib.nvim (required dependency)")
  if pcall(require, "lib.nvim.notify") then
    ok_s("lib.nvim installed (notify + cross-platform helpers)")
  else
    err_s("lib.nvim not found", { "Install WKDSteve/lib.nvim as a dependency" })
  end
  if pcall(require, "lib.nvim.bindings.usercmd.composer") then
    ok_s("lib.nvim.bindings.usercmd.composer available (:Spellcheck/:Translate/:TranslateReplace)")
  else
    err_s("lib.nvim.bindings.usercmd.composer not found — commands will fail to register", {
      "Update WKDSteve/lib.nvim",
    })
  end
end

---@internal
---Reports whether ui.nvim is there. Not a hard dependency (nothing in `setup()` needs it,
---and the checks themselves run without it), but the default output of `:Translate` (the
---popup), the spell panel and item menu, and the pickers and history windows all open
---through `ui.kit`: without it the first `:'<,'>Translate DE` raises a Lua error.
---@return nil
local function check_ui()
  start_s("ui.nvim (popup, panel and pickers)")
  local loaded, err = pcall(require, "ui.kit")
  if loaded then
    ok_s("ui.nvim available (translate popup, spell panel and item menu, pickers, history window)")
  elseif tostring(err):find("module 'ui.kit' not found", 1, true) then
    warn_s(
      "ui.nvim not found — the default :Translate popup, the spell panel and the pickers cannot open",
      { "Install WKDSteve/ui.nvim" }
    )
  else
    -- there, but it raised while loading: say what it said instead of asking for an install
    warn_s(
      "ui.nvim is installed but ui.kit failed to load: " .. (tostring(err):match("[^\n]+") or "?"),
      { "Update WKDSteve/ui.nvim, or check :messages" }
    )
  end
end

---@internal
---Reports which optional external spell tools (typos/cspell/codespell) are on PATH.
---@return nil
local function check_spell_tools()
  start_s("Spell providers (optional external tools)")
  if exe("typos") then
    ok_s("typos — fast tree-wide spell scan available")
  else
    info_s("typos not found (optional; native provider handles cwd via chunked scan)")
  end
  if exe("cspell") then
    ok_s("cspell — CamelCase/snake_case-aware spell checking available")
  else
    info_s("cspell not found (optional)")
  end
  if exe("codespell") then
    ok_s("codespell — available")
  else
    info_s("codespell not found (optional)")
  end
  -- Persistent cspell sidecar (fast, code-aware buffer/live checks).
  if exe("cspell") and exe("node") then
    ok_s('cspell sidecar ready (node + cspell) — add "cspell_server" to spell.providers.buffer')
  elseif exe("cspell") then
    info_s("node not found — persistent cspell sidecar unavailable (one-shot cspell still works)")
  end
end

---@internal
---Reports whether a grammar LSP (harper_ls/ltex) is attached.
---@return nil
local function check_grammar()
  start_s("Grammar providers (optional LSP)")
  local clients = vim.lsp.get_clients and vim.lsp.get_clients() or {}
  local found = {}
  for _, c in ipairs(clients) do
    if c.name == "harper_ls" or c.name == "ltex" then
      found[#found + 1] = c.name
    end
  end
  if #found > 0 then
    ok_s("grammar LSP attached: " .. table.concat(found, ", "))
  else
    info_s("no grammar LSP (harper_ls / ltex) attached — grammar diagnostics disabled")
  end
end

---@internal
---Reports translate engine availability (curl, DeepL key, translate-shell).
---@return nil
local function check_translate()
  start_s("Translate engines")
  if exe("curl") then
    ok_s("curl — google (default, no key) + deepl engines ready")
  else
    err_s("curl not found — google/deepl translate engines will not work", { "Install curl" })
  end

  local ok, cfg_mod = pcall(require, "language.config")
  local key
  if ok then
    local t = cfg_mod.get().translate or {}
    key = (t.deepl and t.deepl.api_key) or nil
  end
  key = key or vim.env.DEEPL_API_KEY
  if key and key ~= "" then
    ok_s("DeepL API key configured (deepl engine usable)")
  else
    info_s("no DeepL key (set translate.deepl.api_key or $DEEPL_API_KEY) — deepl engine disabled")
  end

  if exe("trans") then
    ok_s("trans (translate-shell) — optional shell engine available")
  else
    info_s("trans not found (optional shell engine)")
  end

  -- engine "ai": ai.nvim is a soft companion; its policy decides what may leave.
  local aip = require("language.translate.providers.ai")
  local tcfg = ok and cfg_mod.get().translate or {}
  local why = aip.blocked(tcfg)
  local ai_on = tcfg.engine == "ai" or vim.tbl_contains(tcfg.fallback or {}, "ai")
  if why == nil then
    -- guarded like the rest: an ai.nvim without `policy` (an old one) must not end the report
    local ok_ai, ai_mod = pcall(require, "ai")
    local pol = ok_ai and type(ai_mod.policy) == "function" and ai_mod.policy() or {}
    local a = tcfg.ai or {}
    ok_s(
      ("ai engine ready (ai.nvim; provider %s, model %s; policy: %s)"):format(
        a.provider or "from ai.nvim",
        a.model or "from ai.nvim",
        pol.allowed and ("allow-list " .. table.concat(pol.allowed, ", ")) or "no restriction"
      )
    )
    if pol.bulk_granted and #pol.bulk_granted > 0 then
      warn_s("document text may go to: " .. table.concat(pol.bulk_granted, ", ") .. " (bulk grant)")
    end
  elseif ai_on then
    err_s(
      "ai engine unusable: " .. why,
      { "Install/configure ai.nvim, or pick another translate.engine" }
    )
  else
    info_s("ai engine disabled: " .. why)
  end

  -- translate_markdown(): where its unit cache lives and how big it is.
  local md = {}
  if ok then
    md = (cfg_mod.get().translate or {}).markdown or {}
  end
  if md.disk_cache == false then
    info_s("translate_markdown cache: memory only (translate.markdown.disk_cache = false)")
  else
    local file = vim.fn.stdpath("cache") .. "/language.nvim/translate_markdown.json"
    local size = vim.fn.getfsize(file)
    info_s(
      ("translate_markdown cache: %s (%s, cap %s KiB)"):format(
        file,
        size >= 0 and (math.ceil(size / 1024) .. " KiB") or "not written yet",
        tostring(md.cache_max_kb or 2048)
      )
    )
  end
end

---@internal
---Reports the effective configuration and `'spelllang'` state.
---@return nil
local function check_config()
  start_s("Configuration")
  local ok, cfg_mod = pcall(require, "language.config")
  if not ok then
    err_s("cannot load language.config", { "Call require('language').setup() in your config" })
    return
  end
  local cfg = cfg_mod.get()
  local sp = cfg.spell or {}
  info_s("spell.default_scope = " .. tostring(sp.default_scope))
  info_s(
    "spell.live = " .. tostring(sp.live) .. " (live_scope = " .. tostring(sp.live_scope) .. ")"
  )
  info_s("spell.filetypes = " .. table.concat(sp.filetypes or {}, ", "))
  info_s("translate.engine = " .. tostring((cfg.translate or {}).engine))

  -- Removed options nothing ever read: still accepted by setup(), only mentioned here.
  for _, old in ipairs({
    { "spell", "ui", "preview" },
    { "spell", "ui", "group_by" },
    { "spell", "providers", "order" },
    { "translate", "default_input" },
  }) do
    if vim.tbl_get(cfg, unpack(old)) ~= nil then
      info_s(("%s is set but has no effect; remove it from setup()"):format(table.concat(old, ".")))
    end
  end

  local sl = vim.o.spelllang
  if sl and sl ~= "" then
    ok_s("'spelllang' = " .. sl)
  else
    warn_s("'spelllang' is empty", { "Set it, e.g. `vim.o.spelllang = 'en'`" })
  end
end

---@internal
--- Whether an optional plugin is installed, asked without loading it: a `require` under lazy.nvim runs its
--- `config`, and a report must not start plugins.
---@param mod string
---@param repo string  the name lazy.nvim lists the plugin under
---@return boolean
local function installed(mod, repo)
  local ok, req = pcall(require, "lib.nvim.require")
  if ok and type(req.installed) == "function" then
    return req.installed(mod, { repo = repo })
  end
  return (pcall(require, mod))
end

---@internal
---Reports whether trouble.nvim is installed: without it the spell list silently uses quickfix. Only the
---"select" view asks for it: "picker" (the default) opens the review panel, "quickfix" the quickfix list.
---@return nil
local function check_trouble()
  start_s("trouble.nvim (optional)")
  if installed("trouble", "trouble.nvim") then
    ok_s(
      'trouble.nvim installed — with spell.ui.view = "select" the :Spellcheck list opens in it'
    )
  else
    info_s(
      'trouble.nvim not found (optional; with spell.ui.view = "select" the :Spellcheck list opens in quickfix instead)'
    )
  end
end

---@internal
---Reports whether which-key is installed for group labels.
---@return nil
local function check_which_key()
  start_s("which-key (optional)")
  if pcall(require, "which-key") then
    ok_s("which-key installed — group labels registered")
  else
    info_s("which-key not found (optional; keymap `desc` fields still work standalone)")
  end
end

---@internal
---Reports language.nvim's own docs/install.json via lib.nvim.deps — the
---same `curl` check_translate() already probes, but with its declared
---`why` and a pointer to `:Lib deps show`. Does nothing if lib.nvim.deps
---is unavailable (older lib.nvim).
---@return nil
local function check_lib_deps()
  local ok, deps_health = pcall(require, "lib.nvim.deps.health")
  if not ok then
    return
  end
  start_s("declared tools (lib.nvim.deps)")
  deps_health.report_for("language.nvim")
end

---@internal
---The hover.nvim contribution, and the four states that look alike from outside.
---
--- "`:Hover show` says nothing over a word" has four unrelated causes and one
--- appearance, which is the whole reason this section exists: the switch is
--- off, hover.nvim is not installed, it is installed but too old to honour
--- `on_request`, or everything is wired and the endpoint is the problem. Only
--- the third is a defect, and the last one is reported by the float itself.
---@return nil
local function check_hover()
  start_s("hover.nvim integration (optional)")

  local ok_cfg, config = pcall(require, "language.config")
  if ok_cfg and config.get().hover == false then
    info_s("hover = false -- nothing registered")
    return
  end

  if not pcall(require, "hover.registry") then
    info_s("hover.nvim not installed -- nothing registered, nothing missing")
    return
  end

  local ok_mod, hover = pcall(require, "language.hover")
  if not ok_mod then
    err_s("language.hover failed to load -- the contribution cannot be registered", {
      "Reinstall language.nvim",
    })
    return
  end

  if not hover.registered() then
    warn_s("hover.nvim is installed, but nothing is registered", {
      "setup() registers this; call require('language').setup({}) if you have not.",
    })
    return
  end

  -- The flag is reported rather than assumed. An older hover.nvim ignores an
  -- unknown `on_request` and asks the contribution on the *automatic* trigger
  -- -- which would turn every quiet moment over a word into a request to a
  -- translation endpoint carrying that word. That is the one failure here
  -- nobody would notice from the outside, so it is checked rather than trusted.
  local honoured = false
  local ok_reg, registry = pcall(require, "hover.registry")
  if ok_reg and type(registry.contributors) == "function" then
    for _, c in ipairs(registry.contributors() or {}) do
      if c.name == "language.nvim" and (c.on_request or 0) > 0 then
        honoured = true
      end
    end
  end

  if not honoured then
    warn_s("hover.nvim does not report the contribution as on_request", {
      "This one is worth acting on: without the flag the automatic hover",
      "trigger asks for a translation, and every quiet moment over a word",
      "becomes a network request carrying that word. Update hover.nvim.",
    })
    return
  end

  ok_s(
    ("registered, on request only -- `:Hover show` over a word translates it to %s"):format(
      hover.target()
    )
  )
  if not (ok_cfg and type(config.get().translate.default_target) == "string") then
    info_s(
      "translate.default_target is unset, so the hover falls back to EN -- set it to translate into your own language"
    )
  end
end

---@internal
---What `:Dictate` needs. Nothing is recorded here and no device is asked for.
---@return nil
local function check_dictate()
  start_s("Dictation")
  local ok, cfg_mod = pcall(require, "language.config")
  local cfg = ok and cfg_mod.get().dictate or {}
  if not cfg.input then
    local list = "pactl list short sources"
    if vim.fn.has("win32") == 1 then
      list = "ffmpeg -list_devices true -f dshow -i dummy"
    elseif vim.fn.has("mac") == 1 then
      list = 'ffmpeg -f avfoundation -list_devices true -i ""'
    end
    info_s(
      "no microphone set (dictate.input), :Dictate is off. The names of yours: `" .. list .. "`"
    )
    return
  end
  local why = require("language.dictate").blocked(false)
  if why then
    warn_s("dictation cannot start: " .. why)
  else
    ok_s("dictation is ready: " .. table.concat(cfg.input, " "))
  end
  info_s(
    pcall(require, "ai") and "`:Dictate ai` sends the text through ai.nvim"
      or "ai.nvim not found, `:Dictate ai` needs it (optional)"
  )
end

---Run all `:checkhealth language` sections.
---@return nil
function M.check()
  check_neovim()
  check_lib()
  check_ui()
  check_spell_tools()
  check_grammar()
  check_translate()
  check_dictate()
  check_config()
  check_which_key()
  check_trouble()
  check_hover()
  check_lib_deps()

  -- check_lib() already said so when the composer is missing (an old lib.nvim): no second message
  local has_composer, composer = pcall(require, "lib.nvim.bindings.usercmd.composer")
  if has_composer then
    composer.checkhealth("Spellcheck")
    composer.checkhealth("Translate")
    composer.checkhealth("TranslateReplace")
    composer.checkhealth("Dictate")
  end
end

return M
