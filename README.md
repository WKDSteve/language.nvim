![language-nvim](assets/icons/language-nvim/png/language-nvim-128.png)

> **Beta stage — active development.** This repository is past its first shape and in
> active use, but the surface is not frozen: breaking changes are still possible. Pin a
> commit or tag if you depend on it.

# language.nvim

```
 _               _   _  _____ _    _         _____ ______
| |        /\   | \ | |/ ____| |  | |  /\   / ____|  ____|
| |       /  \  |  \| | |  __| |  | | /  \ | |  __| |__
| |      / /\ \ | . ` | | |_ | |  | |/ /\ \| | |_ |  __|
| |____ / ____ \| |\  | |__| | |__| / ____ \ |__| | |____
|______/_/    \_\_| \_|\_____|\____/_/    \_\_____|______|
                                                     .nvim
```

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
[![Neovim](https://img.shields.io/badge/Neovim-0.11%2B-57A143?logo=neovim&logoColor=white)](https://neovim.io)
[![Lua](https://img.shields.io/badge/Lua-5.1%2FLuaJIT-2C2D72?logo=lua&logoColor=white)](https://www.lua.org)
![Status](https://img.shields.io/badge/status-beta-orange)
[![CI](https://github.com/WKDSteve/language.nvim/actions/workflows/ci.yml/badge.svg)](https://github.com/WKDSteve/language.nvim/actions/workflows/ci.yml)
[![wkd](https://img.shields.io/badge/wkd-family-c6ff3d)](https://wkdsteve.github.io/wkd/p/language/)

> Part of the [wkd](https://wkdsteve.github.io/wkd/) family — see this plugin's [page](https://wkdsteve.github.io/wkd/p/language/) on the site.

Spelling, grammar, translation and synonyms in one plugin, all of it
asynchronous and all of it acting on the buffer you are already in.
Translation needs no translation plugin and no API key: `curl` and the keyless
Google endpoint work with zero configuration (the default popup is drawn with
`ui.nvim`). `:Dictate` writes down what you say, with a speech engine on your own
machine, once you have named a microphone. Subtitle files (`.srt`, `.vtt`) are
recognised on their own: only the cue text is translated, while indices,
timing lines, headers and tags stay byte-identical.

---

## Around it

> **[hover.nvim](https://github.com/WKDSteve/hover.nvim)** — the word under
> the cursor, translated into a float. It is asked only on request rather than
> on every hover, because every answer sends that word to the translation
> service — see [docs/FEATURES/HOVER.md](docs/FEATURES/HOVER.md).
>
> **[filetree.nvim](https://github.com/WKDSteve/filetree.nvim)** — its own
> tree offers "Spell check this" and "Translate this" on a file or a folder
> ([spell](docs/FEATURES/SPELL.md#from-a-node-of-a-tree-view),
> [translate](docs/FEATURES/TRANSLATE.md#from-a-node-of-a-tree-view)).
>
> **[sessions.nvim](https://github.com/WKDSteve/sessions.nvim)** — restores
> your workspace by project and branch. A running spell session is not part of
> it: start it again with `:Spellcheck`.
>
> **[trouble.nvim](https://github.com/folke/trouble.nvim)** — a nicer list for
> the diagnostics of a spell session with `spell.ui.view = "select"`. The
> default review panel does not use it; without it the quickfix list is the
> fallback.
>
> All of the above are soft: without them everything else works unchanged.
> [lib.nvim](https://github.com/WKDSteve/lib.nvim) is the one real
> dependency — see [Requirements](docs/requirements.md).

---

## Documentation

Start at [docs/README.md](docs/README.md), which says what is where and which
question each page answers.

### The Basics

- [Requirements](docs/requirements.md) — Neovim version, required plugins and CLI tools.
- [Installation](docs/installation.md) — every plugin manager, and how to check that it took.
- [Quickstart](docs/quickstart.md) — the first thing to run after installing.

### Configuration

- [What you get with the defaults](docs/what-you-get.md) — the full command/key surface at a glance.
- [All options](docs/configuration.md) — every `setup()` option over the defaults in `lua/language/config/DEFAULTS.lua`.
- [Usage](docs/usage.md) — the command reference: scopes, flags, and how to end each thing again.
- [Glossary](docs/GLOSSARY.md) — the words this repository uses.
- [Bindings](docs/BINDINGS.md) — every keymap, user command and autocmd; each key can be changed or switched off and carries a `desc`.

### The Rest

- [Features](docs/FEATURES/README.md) — one page per theme: spell, translate, thesaurus, dictate, the shared core, and the hover contribution.
- [Workflow](docs/WORKFLOW.md) — how the pieces combine into a habit, and the two traps: `:Translate` against `:TranslateReplace`, and reading the confirmation before `--files=replace`.
- [Health check](docs/health.md) — the eleven `:checkhealth language` sections, and which findings are actually problems.
- [Contributing](docs/CONTRIBUTING.md) — ground rules, project layout, and how to add a provider.
- [Feedback](https://github.com/WKDSteve/language.nvim/issues) — bugs, feature requests and usage questions; broader discussion in [Discussions](https://github.com/WKDSteve/language.nvim/discussions).

`:help language` is the same reference inside the editor.

---

## License

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

language.nvim is released under the [MIT License](https://opensource.org/licenses/MIT).

<!-- connections:begin (written by the app-icons tool of the workshop; change integrations.json there, not this block) -->
## Connections

![language.nvim: what it uses and what uses it](assets/graphs/language.nvim.png)

**Uses**

- [ai.nvim](https://github.com/WKDSteve/ai.nvim): The translation of language.nvim can use ai.nvim as its engine, and reads its provider and its allow-list policy to decide what may be sent. ([picture](assets/graphs/pair/language.nvim--ai.nvim.png))
- [hover.nvim](https://github.com/WKDSteve/hover.nvim): language.nvim registers a preview with hover.nvim (`hover.registry`) when it is installed. ([picture](assets/graphs/pair/language.nvim--hover.nvim.png))
- [ui.nvim](https://github.com/WKDSteve/ui.nvim): The spell panel and the item menu of language.nvim are built on the kit of ui.nvim (`ui.kit`). ([picture](assets/graphs/pair/language.nvim--ui.nvim.png))
- [lib.nvim](https://github.com/WKDSteve/lib.nvim): the shared base of the plugins.

**Used by**

- [mdview.nvim](https://github.com/WKDSteve/mdview.nvim): mdview.nvim translates the preview of a Markdown document with language.nvim (`translate_markdown`) when it is installed. ([picture](assets/graphs/pair/mdview.nvim--language.nvim.png))
<!-- connections:end -->
