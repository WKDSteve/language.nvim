# language.nvim — Bindings

The spell keys are bound by default, the translate and thesaurus keys only when
you set them. Disable any of them by setting the config key to `false`. All of
them carry a `desc`, so they show up in which-key (if installed) and `:map`
without further work. Group labels ("Spell", "Grammar fix") are
registered with which-key automatically when `which_key.enable = true`
(default), on whatever prefix the keys you configured actually share.

`setup({ keymaps = false })` (the same as `keymaps = { enable = false }`) is the master
switch: no keymap is bound at all, neither the global ones nor the session-local ones
(the keys inside the translate window have their own option, below).

Every entry below is a **named action**, declared through
[`lib.nvim.bindings.keymap`](https://github.com/WKDSteve/lib.nvim): the
config key is the action's name, an lhs may be a list of keys
(`panel = { "<leader>ss", "z=" }`), and a misspelled name is reported with
its nearest match instead of silently binding nothing. `to` becomes one
action per language, named `to_<LANG>`.

## Keymaps

| Mode | Default lhs        | Config key                | Action                                            |
|------|---------------------|---------------------------|----------------------------------------------------|
| n    | `<leader>ss`         | `spell.keymaps.panel`     | Review the current buffer (like `:Spellcheck`)     |
| n    | `]s`                 | `spell.keymaps.next`      | Jump to next spelling/grammar issue (session-local) |
| n    | `<leader>z=`         | `spell.keymaps.fix`       | Apply/pick a fix for the issue under cursor (session-local) |
| n    | `<leader>z1`         | `spell.keymaps.fix1`      | Apply the first suggestion directly (session-local) |
| n    | *(off by default)*   | `translate.keymaps.operator` | Operator: `{lhs}{motion}` translates the moved-over text |
| x    | *(off by default)*   | `translate.keymaps.visual`   | Translate the current visual selection            |
| n, x | *(off by default)*   | `translate.keymaps.to.<LANG>` | Translate into that language for one run, whatever `default_target` says |
| n    | *(off by default)*   | `thesaurus.keymap`        | Replace word under cursor with a synonym; `3{lhs}` takes the third directly |
| n    | *(off by default)*   | `dictate.keymaps.toggle`  | Start a dictation; again: end it and insert the text |
| n    | *(off by default)*   | `dictate.keymaps.cancel`  | Give up a dictation |

### Picking a translation target (2026-08-24)

With `default_target` set the operator always used it and never asked;
without one it always asked. Neither is "translate this bit into Spanish,
just now".

`translate.keymaps.to` is one key per language — `to = { EN = "<leader>tE",
DE = "<leader>tD" }` — forcing that target for a single run in both normal
(operator) and visual mode. The force is one-shot: it is consumed by the next
run, so it never leaks into the following unforced one.

A count could not carry the language here. On an operator the count belongs
to the motion (`3{lhs}w` is three words), which is what an operator is
for — so it is a key per language, which is what the audit suggested
too. Unset by default.

### Taking the Nth synonym (2026-08-24)

`3{thesaurus.keymap}` replaces the word with the third synonym without
opening the menu, the way `3z=` takes the third spelling suggestion. The list
already exists at that point; the menu was only ever the way to choose from
it.

`vim.v.count` is read raw, since 0 has to stay distinguishable from 1 — no
count opens the menu, `1` takes the first synonym outright. Out of range is
reported rather than clamped: substituting a different word than the one you
counted would be an edit you did not ask for, and `z=` errors too.

`next`, `fix`, and `fix1` are attached per-buffer while a spell session is
active (see `lua/language/spell/init.lua`). A session exists only with
`spell.ui.view = "quickfix"` or `"select"`; the default review panel has its own
keys ([FEATURES/SPELL.md](FEATURES/SPELL.md#spellgrammar-session)). The rest are
global, registered once in `lua/language/bindings/keymaps/init.lua`.

In a tree view (the own tree of filetree.nvim), `tree = { key = { check = "<lhs>", translate = "<lhs>" } }`
also puts "Spell check this" and "Translate this" on those keys in the tree buffer. No key is bound by
default.

## Keys in the translate window

`:Translate!` binds these on its input buffer only. Each is an action of
`translate.keymaps.window`: give it a key, a list of keys (it replaces the
default list) or `false`; `window = false` binds none. `keymaps = false` at the
top level does not touch them. Two actions of one mode on one key are reported by
`setup()`; only the one bound last works.

| Mode | Default lhs  | Action         | What it does                        |
|------|--------------|----------------|-------------------------------------|
| n    | `q`, `<Esc>` | `close`        | Close the window                    |
| i    | `<C-c>`      | `close_insert` | Close the window from insert mode   |
| n    | `<C-l>`      | `retarget`     | Change the target language          |
| n    | `<C-r>`      | `reverse`      | Use the translation as the new input |
| n    | `<C-h>`      | `history`      | Open the translation history        |
| n    | `<C-y>`      | `copy`         | Copy the translation                |

## User commands

Each is its own [`lib.nvim.bindings.usercmd.composer`](https://github.com/WKDSteve/lib.nvim)
verb (a flat `path = {}` root route — no subcommand tree), defined in
`lua/language/bindings/usrcmds/init.lua`.

| Command             | Defined in                          | Purpose |
|----------------------|--------------------------------------|---------|
| `:Spellcheck`        | `lua/language/bindings/usrcmds/init.lua`  | Spell/grammar review — `[lang] [buffer\|visible\|cwd\|path=<p>\|clear\|refresh]` |
| `:Translate`         | `lua/language/bindings/usrcmds/init.lua`  | Translate (popup by default) — `<lang> [--nocode\|--output=<m>\|--files=<m>\|--force] [cword\|selection\|buffer\|visible\|cwd\|path=<p>]`; `!` opens the interactive window |
| `:TranslateReplace`  | `lua/language/bindings/usrcmds/init.lua`  | Translate and replace in place — `<lang> [--nocode] [selection\|buffer\|visible\|cwd\|path=<p>]`; `!` overwrites files without asking |
| `:TranslateOffice`   | `lua/language/bindings/usrcmds/init.lua`  | Translate a `.pptx` / `.docx` into a copy `name.<lang>.ext` next to it — `<file> <lang>`; asks before it replaces an existing copy, `!` does not |
| `:Dictate`           | `lua/language/bindings/usrcmds/init.lua`  | Speak into the buffer — `[plain\|ai]`; the first one records, the second one inserts; `!` gives up |

`cword` is the scope for a single word: `:Translate DE cword` translates the
word the cursor is on and nothing else. It is a **character** region rather
than a line range — rounding a word up to its line would translate the line,
which is a different command. `:Spellcheck` declines the word by name rather
than falling through to the buffer, which would be a wrong answer in the shape
of a right one.

The float `:Translate` shows its result in (output `popup`) is entered and closes with a buffer-local
`q` or `<Esc>`.

The same word-finding answers `:Hover show` when
[hover.nvim](https://github.com/WKDSteve/hover.nvim) is installed — asked
only on an explicit request, never on its automatic trigger, because every
answer is a network request carrying the word under the cursor. See
[FEATURES/HOVER.md](FEATURES/HOVER.md).

The commands support tab-completion for language codes, scopes, and flags. Set
`commands = false` in `setup()` to skip registering them entirely.

An unrecognized `--flag` on `:Translate`/`:TranslateReplace` now reports a
clear error (composer's declared-flags gate runs before the handler) instead
of being silently ignored, as it was pre-composer. Actual dispatch for valid
input is otherwise unchanged — the handlers still parse the raw argument
string themselves rather than composer's bound positional args, since the
grammar classifies tokens by shape in any order (scope word, `path=<p>`,
`--flag[=value]`, or the bare language code), not strict positional slots.

Likewise, a positional token on `:Translate`/`:TranslateReplace` that is
neither the language nor a recognized scope word — most often a typo such as
`selction` for `selection` — is now a reported error instead of being
silently dropped and falling through to the default (whole-buffer) scope.

## Autocmds

All grouped under the `language_nvim` augroup (`lua/language/bindings/autocmds/init.lua`).

| Event(s)                    | Condition                            | Purpose |
|------------------------------|----------------------------------------|---------|
| `BufDelete`                  | always                                 | GC per-buffer spell-session state; detach live diagnostics |
| `BufWinEnter`, `FileType`    | `spell.live = true`                    | Initial live spell scan when a matching buffer becomes visible |
| `TextChanged`, `InsertLeave` | `spell.live = true`                    | Debounced live spell rescan on edits |
| `WinScrolled`                | `spell.live = true` and `spell.live_scope = "visible"` | Rescan as the viewport moves |
| `BufWritePre`                | `spell.guard.block_write_on_error = true` | Abort `:w` (`:wq`, `:x`, `:wall`, `:silent! w`) while spelling errors remain on a matching filetype; the text stays modified (bypass with `:w!` or `:noautocmd w`) |

Outside that group:

| Group | Event(s) | Condition | Purpose |
|-------|----------|-----------|---------|
| `language_translate_window` | `TextChanged`, `TextChangedI`, `WinClosed` | while the translate window is open | Live translation of the input buffer; close both windows together |
| `language_media_transcript` | `User MediaTranscriptWritten` | `media` not `false` | Offer to translate a transcript media.nvim wrote (a message only) |
| `LanguageMarkdownCache` | `VimLeavePre` | once the disk cache of Markdown translation has something to write | Flush the cache to disk |
| `language_nvim_cspell_server` | `VimLeavePre` | once the cspell sidecar has started | Stop the sidecar |
