# What you get with the defaults

| Command / key | Does |
| --- | --- |
| `:Spellcheck [lang] [scope]` | Review buffer, `visible`, `cwd` or `path=<p>` in the panel (with `spell.ui.view = "quickfix"`: toggle a session) |
| `:Spellcheck clear` / `refresh` | End the session and drop the diagnostics, or rescan |
| `:Translate <lang> [scope]` | Translate into a popup; the buffer is not touched |
| `:Translate <lang> --output=<m>` | `popup`, `replace`, `buffer`, `vsplit`, `split`, `tab`, `insert`, `clipboard` or `notify` |
| `:Translate!` | Interactive window, translating live as you type; a range pre-fills it |
| `:TranslateReplace <lang> [scope]` | The mutating counterpart — always replaces, no `--output=` |
| `:Dictate` | Speak into the buffer; does nothing until `dictate.input` names a microphone |
| `--nocode` | Skips fenced code blocks and lines with inline code in replace-style output |
| `.srt` / `.vtt` files | Translated cue text only: index, timing, header and tags stay byte-identical; no switch needed |
| `<leader>ss` | Review the current buffer (same as `:Spellcheck`) |
| `]s` · `<leader>z=` · `<leader>z1` | Next issue · fix and advance · take the first suggestion (only during a `"quickfix"` / `"select"` session) |

Every other key — the translate operator, the visual-mode map, one key per
target language, the thesaurus swap, the dictation — is off by default and named in
[BINDINGS.md](BINDINGS.md). The full command surface, with all flags
and scopes, is [usage.md](usage.md).
