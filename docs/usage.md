# Usage

```vim
:Spellcheck                 " check the current buffer in the review panel
:Spellcheck en cwd          " all text files under cwd (recursive, CLI preferred, otherwise native tree walking)
:Spellcheck de path=~/notes " file or folder; a blank in a name is written `\ `
:Spellcheck clear           " end session, remove diagnostics
:Spellcheck refresh         " rescan

:'<,'>Translate DE           " popup with the translation, buffer untouched
:Translate FR --output=vsplit " translation in a new vertical split
:'<,'>TranslateReplace DE    " selection to German, REPLACES the text (classic behavior)
:TranslateReplace EN --nocode " replaces, skips code blocks and lines with inline code
:Translate!                  " interactive window (live translation while typing)
:'<,'>Translate! DE          " window pre-filled with the selection, target DE
:Translate DE cwd            " select files in cwd (Tab) & translate → name.DE.ext
:TranslateReplace DE cwd     " select files & overwrite in place (with confirmation)
```

Default keymap: `<leader>ss` opens the review panel for the current buffer
(configurable). With `spell.ui.view = "quickfix"` (or `"select"`) `:Spellcheck`
and the key instead toggle a session with a list; during it `<leader>z=` fixes
and advances, `<leader>z1` accepts the first suggestion and advances, `]s` jumps
to the next issue.
