# Configuration

`setup()` merges over the defaults (see `lua/language/config/DEFAULTS.lua`).
The options and their defaults
(`custom` hooks and `nil` values are shown commented out):

```lua
require("language").setup({
  -- Register an on-request position preview with hover.nvim: `:Hover show`
  -- over a word answers with its translation. Never on hover's automatic
  -- trigger -- every answer is a network request carrying that word. A no-op
  -- without hover.nvim installed. See docs/FEATURES/HOVER.md.
  hover = true,
  -- Master switch of every keymap the plugin binds; `keymaps = false` is the same as
  -- `{ enable = false }`. See docs/BINDINGS.md.
  keymaps = { enable = true },
  spell = {
    default_scope = "buffer",    -- "buffer" | "visible" | "cwd" | "path" (setup() refuses anything else);
                                 -- used without a scope word and a range (:Spellcheck, panel key, Lua);
                                 -- "path" names no file there, so it asks for path=<p>
    live = false,                -- true = continuous inline diagnostics while typing
    live_scope = "visible",      -- "visible" (visible range only) | "buffer"
    scan_debounce_ms = 400,
    filetypes = { "markdown", "text", "gitcommit", "tex", "rst", "asciidoc", "help" },
    providers = {
      buffer = { "native", "lsp" },
      cwd = { "typos", "native" },          -- a CLI is preferred for a tree scan
      native = { spelllang = nil },          -- nil = Vim's 'spelllang'
      lsp = { enable = true, servers = { "harper_ls", "ltex" } },
      -- custom = { cmd = function(scope, cfg) ... end, parse = function(out, base) ... end },
      -- used when "custom" is listed in `providers.cwd`
      -- true: the codespell/cspell configuration of the checked project counts.
      -- It is somebody else's file; see docs/FEATURES/SPELL.md.
      trust_project_config = false,
      cspell_server = { timeout_ms = 6000 }, -- how long one check of the cspell sidecar may take
    },
    ui = {
      view = "picker",        -- the review panel; "quickfix": a session with the qf list;
                              -- "select": the same with trouble.nvim when installed
      -- How long to wait after an LSP code action before re-reading the
      -- buffer. There is no completion signal to hook, so this is a guess at
      -- the server's latency -- raise it for a slow one.
      lsp_refresh_delay_ms = 500,
      dedupe = true,
    },
    dictionary = {
      ignore_file = vim.fn.stdpath("state") .. "/language/spell_ignore.txt",
      use_spellfile = true,
      replace_all = true,     -- apply a suggestion to all identical errors in scope
    },
    guard = { block_write_on_error = false }, -- true = abort :w on spelling errors (docs/BINDINGS.md)

    -- Code features
    word_split = { enable = true, min_length = 4 }, -- split CamelCase/snake_case into sub-words
    regions = { treesitter_spell = true, skip_urls = true, skip_emails = true },
    programming_dict = false, -- opt-in: technical word list (git, kubernetes, treesitter, …)
    -- Your own session word lists, e.g. domain or product vocabulary:
    -- { ["my-list"] = { "word1", "word2" } }. Like `zG`: every 'spelllang',
    -- gone on exit, your 'spellfile' untouched.
    extra_wordlists = {},

    -- Performance/safety caps
    max_highlights = 100,   -- max inline diagnostics per buffer (panel still shows all of them)
    max_file_lines = 20000, -- above this: no live scan, and the native tree walk skips the file
    skip_readonly = true,

    -- Opt-in: additionally mark issues directly in the buffer via extmark,
    -- independent of vim.diagnostic.config().
    highlights = { enable = false, style = "underline" }, -- style: "underline"|"undercurl"

    -- `panel` is global; `next`/`fix`/`fix1` are bound only during a session (ui.view = "quickfix" or "select")
    keymaps = { panel = "<leader>ss", next = "]s", fix = "<leader>z=", fix1 = "<leader>z1" },
  },
  translate = {
    engine = "google",           -- "google" (keyless) | "deepl" | "shell" | "ai" | "custom"
    fallback = { "google" },     -- engine chain used if the selected engine is unavailable or its request fails (only listed engines are tried)
    default_output = "popup",    -- popup | replace | buffer | vsplit | split | tab | insert | clipboard | notify
    default_langs = { "EN", "DE", "FR", "ZH", "JA" },
    nocode_default = false,
    default_target = nil,        -- fixed target language for motion/visual maps and `:Translate!`; nil = ask
                                 -- (the hover falls back to "EN" instead: it has nowhere to ask from)
    border = "rounded",          -- of the `:Translate!` windows ("single", "none", ...); "" follows 'winborder'
    timeout_ms = 8000,           -- per request: a large input is split into several, each gets this budget
    max_chars = 0,               -- lower the per-request block budget in bytes (DeepL: bytes + 8 per line; 0 = provider default)
    max_blocks = 50,             -- most requests one call may need; more is refused before the first (0 = no limit)
    block_pause_ms = nil,        -- pause between the requests of one call; nil = engine default (google/shell 300 ms)
    deadline_ms = 0,             -- budget for the whole call across all its requests (0 = none)
    deepl = { api_key = nil },   -- or $DEEPL_API_KEY
    ai = { max_chars = 6000, concurrency = 2, max_total_chars = 500000 }, -- engine "ai" (ai.nvim); also provider, model, glossary, style
    -- require("language").translate_markdown(): Markdown-safe, line-true document translation
    markdown = {
      concurrency = 3,           -- requests in flight at once
      max_chars = 3000,          -- masked bytes per request
      disk_cache = true,         -- keep translated units in stdpath("cache")/language.nvim
      cache_max_kb = 2048,       -- size cap of that file, oldest entries go first
      keep = {},                 -- words that are never translated, e.g. { "Neovim" }
    },
    -- Opt-in motion/visual keymaps (off by default, to avoid claiming keys):
    --   operator: <lhs>{motion} translates the text object (e.g. gtrip)
    --   visual:   <lhs> translates the selection
    keymaps = {
      operator = false,
      visual = false,
      to = {},           -- one key per forced target language, e.g. { EN = "<lhs>" }
      -- keys inside `:Translate!`; per action a key, a list or false (window = false: none)
      window = { close = { "q", "<Esc>" }, close_insert = "<C-c>", retarget = "<C-l>",
                 reverse = "<C-r>", history = "<C-h>", copy = "<C-y>" },
    },
    -- custom = { cmd = function(lines, target) return { "trans", "-b", ... } end,
    --           parse = function(out) return vim.split(out, "\n") end,
    --           max_bytes = nil },  -- raise the block budget if cmd does not put the text in argv
    -- :Translate history picker and <C-h> in the translate window
    history = {
      enable = true,
      max = 50,
      persist = false,   -- true = also save to disk across sessions
      file = vim.fn.stdpath("state") .. "/language/translate_history.json",
    },
    -- :Translate cwd / path=<p> (several files); `--files=<mode>` overrides `output`
    files = {
      output = "suffix",  -- suffix (name.<TARGET>.ext) | replace | buffers
      extensions = { "md", "markdown", "txt", "text", "rst", "adoc", "asciidoc", "tex", "org", "srt", "vtt" },
      max_kb = 512,
    },
  },
  thesaurus = {
    enable = true,
    source = "datamuse", -- "datamuse" | "custom"
    max = 20,
    timeout_ms = 6000,
    keymap = false, -- opt-in: replace the word under the cursor with a synonym
    -- custom = function(word, cb) cb({ "syn1", "syn2" }) end,
  },

  dictate = {
    input = nil,       -- the microphone as ffmpeg takes it; nil: nothing is recorded. See docs/FEATURES/DICTATE.md
    -- input = { "-f", "dshow", "-i", "audio=<name>" },
    ffmpeg = "ffmpeg",
    max_seconds = 300, -- a recording ends by itself after that
    -- lang = "de", model = "small", engine = "whisper_cpp",  -- unset: as media.nvim is configured
    ai = {
      enable = false,  -- true: every dictation goes through ai.nvim (its provider gets the text)
      -- provider = "ollama", model = "...", prompt = "...",
    },
    keymaps = { toggle = false, cancel = false }, -- opt-in, e.g. toggle = "<leader>di"
  },

  commands = true,           -- false = register no user commands at all

  -- "Spell check this" / "Translate this" on a file or folder of a tree view
  -- (the own tree of filetree.nvim reads them from lib.nvim's registry).
  -- true: in the tree's menu and action list. A table also puts them on keys
  -- in the tree buffer: { key = { check = "<leader>sc", translate = "<leader>st" } }.
  -- false: not offered. See docs/FEATURES/SPELL.md and TRANSLATE.md.
  tree = true,

  -- A transcript that media.nvim has just written (`User MediaTranscriptWritten`): one message names
  -- the `:Translate` command for it. Never translates by itself; no media.nvim, no event.
  -- false: not offered. See docs/FEATURES/TRANSLATE.md.
  media = true,
  which_key = { enable = true },

  -- One-time "which CLI tools does this plugin want, and why" popup on
  -- first setup() after install (via lib.nvim.deps). false disables it for
  -- this plugin specifically, right here in the spec passed to setup() —
  -- no vim.g needed. See README "Health".
  deps_popup = true,
})
```

## `translate.ai.*`: provider, model, glossary, style

These four apply to the engine `ai` only (`translate.engine = "ai"`, or `ai` in
`translate.fallback`). All default to `nil`. A value of another type, or an
empty string or table, is ignored and counts as `nil`; `setup()` does not warn
about it.

| Option | Type | Default | Effect |
| --- | --- | --- | --- |
| `provider` | `string?` | `nil` | ai.nvim provider id, sent with every request; `nil` leaves the choice to ai.nvim. A named provider outside ai.nvim's allow-list and without a bulk grant makes the engine unusable: no text is sent. |
| `model` | `string?` | `nil` | Model sent with every request; `nil` leaves it to ai.nvim. |
| `glossary` | `table?` | `nil` | `{ Term = "Begriff" }` gives fixed translations, a list `{ "Neovim" }` names terms to keep as they are. The entries are added, sorted, to the system prompt; entries that are not strings are skipped. |
| `style` | `string?` | `nil` | Tone, e.g. `"formal, second person"`, added to the system prompt as a `Style:` line. |

The system prompt counts against `translate.ai.max_chars`, so a long glossary
or style leaves less room for text per request. All four are part of the cache
key of `translate_markdown`: changing one never serves old translations. The
engine itself is described in
[FEATURES/TRANSLATE.md](FEATURES/TRANSLATE.md#ai-engine-ai-through-ainvim).
