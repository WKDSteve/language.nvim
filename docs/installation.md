# Installation

See [requirements.md](requirements.md) for the full required/optional list.
Run `:checkhealth language` after installing: it reports each dependency
separately, with what it is used for, so a missing optional one is not
mistaken for a broken install.

## lazy.nvim

```lua
{
  "WKDSteve/language.nvim",
  dependencies = { "WKDSteve/lib.nvim", "WKDSteve/ui.nvim" },
  event = "VeryLazy",
  opts = {},
}
```

A command trigger (`cmd = { "Spellcheck", "Translate", "TranslateReplace", "TranslateOffice" }`)
works too, and is the leaner choice if you only ever use the commands. Prefer
`event = "VeryLazy"` if you turn on the opt-in live spell scan (`spell.live`):
that one attaches its debounced scanner in `setup()`, so it can only report on
buffers opened after the plugin loaded.

## packer.nvim

```lua
use {
  "WKDSteve/language.nvim",
  requires = {
    "WKDSteve/lib.nvim", -- required
    "WKDSteve/ui.nvim", -- popup, spell panel and pickers
  },
  config = function()
    require("language").setup()
  end,
}
```

## vim-plug

```vim
Plug 'WKDSteve/lib.nvim' " required
Plug 'WKDSteve/ui.nvim'  " popup, spell panel and pickers
Plug 'WKDSteve/language.nvim'

lua require("language").setup()
```

## Verifying the installation

```vim
:checkhealth language
:Spellcheck
:Translate
```
