# Health

```vim
:checkhealth language
```

Twelve sections. Each optional tool is reported `info` when absent, not
`warn` — a missing optional spell/grammar backend just means fewer engines
to choose from, never a broken install.

| Section | Checks |
|---|---|
| Neovim | `>= 0.11` required (`error` below it); `vim.spell.check` (the native spell provider) |
| `lib.nvim` (required dependency) | The plugin itself, plus `lib.nvim.bindings.usercmd.composer` (the `:Spellcheck`/`:Translate`/`:TranslateReplace` command layer) |
| ui.nvim (popup, panel and pickers) | `ui.kit` loadable? `warn` (never `error`: nothing in `setup()` needs it) when not — the default `:Translate` popup, the spell panel and item menu, the pickers and the history window open through it, so the first use would raise a Lua error. The composer sections at the end are skipped without a second message when an old `lib.nvim` lacks the composer (the `lib.nvim` section has said so already) |
| Spell providers (optional external tools) | `typos`, `cspell`, `codespell` — each independently `info` if missing; separately, `node` for the persistent `cspell` sidecar (`spell.providers.buffer = "cspell_server"`) |
| Grammar providers (optional LSP) | Whether a `harper_ls` or `ltex` client is running |
| Translate engines | `curl` (needed by the default `google` and the `deepl` engine — `error` if missing), a configured DeepL API key, `trans` (translate-shell, the optional `shell` engine), the `ai` engine (ai.nvim loadable, provider/model, policy allow-list and bulk grants; `error` when it is the configured engine but unusable), and where the `translate_markdown` unit cache lives and how big it is (`info`) |
| Dictation | `dictate.input` set (`info` when not, with the command that lists the devices), `ffmpeg`, media.nvim and a speech engine; whether ai.nvim is there. Nothing is recorded |
| Configuration | Dumps `spell.default_scope`, `spell.live` / `live_scope`, `spell.filetypes`, `translate.engine`; names removed options that are still set (`spell.ui.preview`, `spell.ui.group_by`, `spell.providers.order`, `translate.default_input`; they have no effect); separately checks `'spelllang'` is actually set (`warn` if empty — nothing here sets it for you) |
| which-key (optional) | Whether group labels get registered; keymap `desc` fields work either way |
| trouble.nvim (optional) | With `spell.ui.view = "select"`, whether the `:Spellcheck` list opens in trouble.nvim; without it, quickfix. The default review panel does not use it |
| Declared tools (`lib.nvim.deps`) | Cross-check against [install.json](install.json) |
| hover.nvim integration (optional) | Whether anything is registered, and — only when it should be — whether hover.nvim actually reports the contribution as `on_request` |

The hover section is the one worth reading carefully: `hover = false` and
"hover.nvim not installed" are both `info`, not `warn` — two different
reasons nothing is registered, neither a problem. A `warn` there only
fires when hover.nvim **is** installed and `hover.nvim`'s own registry
disagrees with what this plugin thinks it registered.

Thesaurus lookups (`opts.thesaurus.keymap`, see
[FEATURES/THESAURUS.md](FEATURES/THESAURUS.md)) go through Datamuse, a web
API with no local binary, so there is no thesaurus-specific health check
to run.
