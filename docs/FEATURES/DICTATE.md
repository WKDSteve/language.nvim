# Dictate

Speak instead of type: `:Dictate` records, `:Dictate` again ends the recording,
and what was said is inserted where the cursor was when you started. Move on
or switch buffers in the meantime, the text still goes to its place.

The recording stays on the machine: `ffmpeg` writes it, and a local Whisper
engine of [media.nvim](https://github.com/WKDSteve/media.nvim) turns it into
text. It is deleted in every outcome, also when you give up or leave Neovim,
and media.nvim is told to keep nothing of it in its cache.

## Setup

Nothing is recorded until you name your microphone in `dictate.input`, in the
words of ffmpeg:

```lua
require("language").setup({
  dictate = {
    -- Windows; the names: ffmpeg -list_devices true -f dshow -i dummy
    input = { "-f", "dshow", "-i", "audio=Microphone (USB Audio)" },
    -- Linux: { "-f", "pulse", "-i", "default" }   macOS: { "-f", "avfoundation", "-i", ":0" }
    lang = "de", -- spoken language; unset: as media.nvim is configured
    keymaps = { toggle = "<leader>di", cancel = "<leader>dx" },
  },
})
```

It needs `ffmpeg` and media.nvim with a speech engine (`:checkhealth media`).
`:checkhealth language` says what is missing, and so does `:Dictate`, before
you have spoken. The other options are in
[configuration.md](../configuration.md).

## Use

| Command | Does |
| --- | --- |
| `:Dictate` | Start; again: end the recording, transcribe, insert |
| `:Dictate plain` | The same, inserted as it was said, whatever `dictate.ai.enable` says |
| `:Dictate ai` | The same, but ai.nvim makes written text of it first |
| `:Dictate!` | Give up: nothing is inserted |

The word after `:Dictate` counts when you start.

A recording is always visible: a progress message says so, and
`require("language").dictate_status()` returns `REC 0:12`, `transcribing`,
`improving` or an empty string for your statusline. It ends by itself after
`dictate.max_seconds` (300) and is then transcribed.

A blank is added to the words around the text where one is missing. When the
buffer is gone or cannot be changed any more, the text is in the unnamed
register.

## With ai.nvim

`:Dictate ai`, or `dictate.ai.enable = true` for every dictation, sends the
text through [ai.nvim](https://github.com/WKDSteve/ai.nvim) to fix punctuation
and misheard words and to leave out filler words. **The text then goes to the
provider ai.nvim is configured with**, which may be a web service; the sound
never does. Without an answer the words are inserted as they were said.
`dictate.ai.prompt` changes what is asked for.

- **Module:** `dictate/init.lua` (`toggle`, `cancel`, `status`), `dictate/recorder.lua`
- **Commands:** `:Dictate`
- **Keymaps:** `opts.dictate.keymaps` (off by default) — [keymaps](../BINDINGS.md#keymaps)
- **Lua:** `require("language").dictate({ ai = true })`, `dictate_cancel()`, `dictate_status()`
