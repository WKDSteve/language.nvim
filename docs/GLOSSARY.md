# Glossary

The words this repository uses, explained as far as they matter here. It is not
a manual: each entry says what the term means in language.nvim and where to read
more. How to use the commands is in [usage.md](usage.md).

- [Terms of this plugin](#terms-of-this-plugin)
- [Spelling and grammar](#spelling-and-grammar)
- [Translation](#translation)
- [Neovim](#neovim)
- [Tools and libraries](#tools-and-libraries)

## Terms of this plugin

| Term | Meaning here | More |
| --- | --- | --- |
| **Scope** | What a command acts on: `buffer`, `visible`, `cwd`, `path=<p>` or `selection`, and for `:Translate` also `cword` (the word under the cursor). | [FEATURES/CORE.md](FEATURES/CORE.md#unified-scope-model) |
| **Contribution on request** | The translation this plugin registers with hover.nvim is asked only on `:Hover show`, never on hover's automatic trigger, because each one sends the word to a service. | [FEATURES/HOVER.md](FEATURES/HOVER.md#it-is-on_request-and-that-is-not-decoration) |

## Spelling and grammar

| Term | Meaning here | More |
| --- | --- | --- |
| **Spell session** | The review mode of one buffer with `spell.ui.view = "quickfix"` or `"select"`, started and ended by `:Spellcheck`: issues become diagnostics you jump between and fix. The default view is a review panel instead. | [FEATURES/SPELL.md](FEATURES/SPELL.md#spellgrammar-session) |
| **Issue** | One finding of the session, a misspelled word or a grammar or style remark. | [FEATURES/SPELL.md](FEATURES/SPELL.md#spellgrammar-session) |
| **Provider** (spell) | What finds the issues: Neovim's own spell check (`native`), a tool (`cspell`, `codespell`, `typos`), a language server for grammar, or your own `custom` command. | [FEATURES/SPELL.md](FEATURES/SPELL.md#external-spellgrammar-providers) |
| **Project configuration** | The cspell or codespell settings of the project being checked. They do not count unless `trust_project_config` is `true`. | [FEATURES/SPELL.md](FEATURES/SPELL.md#external-spellgrammar-providers) |
| **cspell sidecar** | An optional `node` process that stays running and checks without a cold start (`cspell_server`). | [FEATURES/SPELL.md](FEATURES/SPELL.md#cspell-sidecar-persistent-node-process) |
| **Live scan** | Optional checking while you type, without a session (`spell.live`). | [FEATURES/SPELL.md](FEATURES/SPELL.md#live-scan) |
| **Directive** | A comment such as `language:disable-line`, `disable-next-line` or `disable-file` that silences the native check. | [FEATURES/SPELL.md](FEATURES/SPELL.md#silencing-false-positives) |

## Translation

| Term | Meaning here | More |
| --- | --- | --- |
| **Engine** | What translates: `google` (keyless, the default), `deepl`, `shell` (translate-shell), `ai` or your own `custom` command. | [FEATURES/TRANSLATE.md](FEATURES/TRANSLATE.md#engines-with-fallback-chain) |
| **Fallback chain** | The engine plus the ones listed in `translate.fallback`, tried in order. Text never goes to an engine you did not list. The `ai` engine never hands over to another. | [FEATURES/TRANSLATE.md](FEATURES/TRANSLATE.md#engines-with-fallback-chain) |
| **Output** | Where the result goes (`--output=`): a popup by default, which leaves the buffer alone, or for example `replace`, a split or the clipboard. | [FEATURES/TRANSLATE.md](FEATURES/TRANSLATE.md#translate--translatereplace) |
| **Block** | One request of a large input. The text is cut on line boundaries to what the engine accepts; `translate.max_blocks` limits how many requests one call may need. | [FEATURES/TRANSLATE.md](FEATURES/TRANSLATE.md#large-inputs-chunking) |
| **Placeholder** | `{1}`, `{2}`, ...: stands for a link target, code or formatting boundary while Markdown or Office text is translated, and is put back afterwards. | [FEATURES/TRANSLATE.md](FEATURES/TRANSLATE.md#never-broken-validation-retry-fall-back) |
| **Cue** | One timed text of a subtitle file (`.srt`, `.vtt`). Only its text is translated, timing and tags stay as they are. | [README](../README.md) |
| **Bulk grant** | Your confirmation in ai.nvim that a provider outside its allow-list may receive whole documents. Without it the `ai` engine refuses. | [FEATURES/TRANSLATE.md](FEATURES/TRANSLATE.md#ai-engine-ai-through-ainvim) |
| **Thesaurus** | Replacing the word under the cursor with a synonym, looked up at Datamuse by default. | [FEATURES/THESAURUS.md](FEATURES/THESAURUS.md) |

## Neovim

| Term | Meaning here | More |
| --- | --- | --- |
| **Spell file, session word list** | The word lists this plugin adds for programming terms and `extra_wordlists` last for the session only, like `zG`; your `'spellfile'` is not touched. | [FEATURES/SPELL.md](FEATURES/SPELL.md#code-aware-detection) |
| **Health check** | `:checkhealth language`: which spell tools and translate engines work on this machine. | [health.md](health.md) |

## Tools and libraries

| Term | Meaning here | More |
| --- | --- | --- |
| **curl** | Required for translation and thesaurus; it carries the requests. | [requirements.md](requirements.md) |
| **lib.nvim** | Shared base of the plugins of this family: command layer, notifications, file writes, progress. | [lib.nvim](https://github.com/WKDSteve/lib.nvim) |
| **ui.nvim** | Its `ui.kit` draws the `:Translate` popup, the spell panel and item menu, the pickers and the history. Optional for everything else. | [ui.nvim](https://github.com/WKDSteve/ui.nvim) |
| **testing.nvim** | Test runner of this family; runs the specs headless. | [testing.nvim](https://github.com/WKDSteve/testing.nvim) |
