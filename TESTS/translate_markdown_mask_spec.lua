-- TESTS/translate_markdown_mask_spec.lua -- translate/markdown/mask.lua: what is
-- protected, that the placeholder is ASCII, and the gate that decides whether an
-- engine's answer may be accepted.

return function(H)
  local mask = require("language.translate.markdown.mask")

  ---@param text string
  ---@param opts? table
  local function roundtrip(text, opts)
    local masked, mk = mask.mask(text, opts)
    return masked, mk, mask.unmask(masked, mk)
  end

  -- Whatever is masked comes back byte for byte.
  local samples = {
    "Ein `code` und ``zwei `ticks` drin`` ok",
    'Siehe [Text](https://x.y/a_(b) "Titel") und ![Alt](bild.png).',
    "Referenz [Text][ref] und [Kollaps][] und [kurz].",
    "Auto <https://example.org> und <mail@example.org> und <b>fett</b> und <!-- c -->.",
    "Entity &amp; und &#123; und {#id} und {.klasse} und {3}.",
    "Bare https://example.org/pfad?x=1. Ende und Fussnote[^1].",
    "Escaped \\`nicht\\` und \\[nicht\\](x) bleibt.",
    "[Verschachtelt ![Bild](a.png) im Text](https://x.y)",
    "Ungeschlossen `ticks und [klammer und <tag und &",
    "",
    "nur Text",
  }
  for _, s in ipairs(samples) do
    local _, _, back = roundtrip(s, { defs = { ["kurz"] = true } })
    H.eq(back, s, "round trip: " .. s)
  end

  -- inline code ----------------------------------------------------------------------
  do
    local masked, mk = mask.mask("Nutze `foo bar` jetzt")
    H.eq(masked, "Nutze {1} jetzt")
    H.eq(mk.toks[1], "`foo bar`")
    masked, mk = mask.mask("Doppelt ``a ` b`` hier")
    H.eq(masked, "Doppelt {1} hier", "a longer run closes only with a run of its own length")
    H.eq(mk.toks[1], "``a ` b``")
    masked = mask.mask("Offen `ticks bleiben")
    H.eq(masked, "Offen `ticks bleiben", "an unclosed backtick is plain text")
  end

  -- links: the text stays translatable, both halves are placeholders ------------------------
  do
    local masked, mk = mask.mask('Siehe [die Doku](https://x.y/z "Titel") jetzt')
    H.eq(masked, "Siehe {1}die Doku{2} jetzt")
    H.eq(mk.toks[1], "[")
    H.eq(mk.toks[2], '](https://x.y/z "Titel")')
    H.eq(mk.pair[1], 2, "the halves are paired")

    masked, mk = mask.mask("![Ein Bild](a.png)")
    H.eq(masked, "{1}Ein Bild{2}")
    H.eq(mk.toks[1], "![")

    masked = mask.mask("[Text](https://x.y/a_(b)) danach")
    H.eq(masked, "{1}Text{2} danach", "balanced parentheses in the destination")

    masked, mk = mask.mask("[`code` im Link](#abschnitt)")
    H.eq(masked, "{1}{2} im Link{3}", "code inside link text is masked on its own")
    H.eq(mk.toks[2], "`code`")

    masked = mask.mask("Ein [Text][ref] hier")
    H.eq(masked, "Ein {1}Text{2} hier", "a reference link masks its label half")

    masked = mask.mask("Das [Kollaps][] und [kurz] hier", { defs = { ["kurz"] = true } })
    H.eq(masked, "Das {1} und {2} hier", "collapsed and shortcut references are masked whole")

    masked = mask.mask("Eine [Klammer] ohne Definition")
    H.eq(masked, "Eine [Klammer] ohne Definition", "brackets without a target stay text")
  end

  -- the rest -------------------------------------------------------------------------------------
  do
    local masked = mask.mask("Hier <https://example.org> und <b>fett</b>.")
    H.eq(masked, "Hier {1} und {2}fett{3}.")
    masked = mask.mask("Auf https://example.org/a. ist Ende")
    H.eq(masked, "Auf {1}. ist Ende", "trailing punctuation is not part of a bare URL")
    masked = mask.mask("a &amp; b")
    H.eq(masked, "a {1} b")
    masked = mask.mask("Ein {3} Literal")
    H.eq(
      masked,
      "Ein {1} Literal",
      "a literal {3} of the source is a token, so it cannot be confused"
    )
    masked = mask.mask("Fussnote[^note] da")
    H.eq(masked, "Fussnote{1} da")
    masked = mask.mask("Das ist Neovim und mdview.nvim.", { keep = { "Neovim", "mdview.nvim" } })
    H.eq(masked, "Das ist {1} und {2}.", "keep words (proper names) are placeholders")
    masked = mask.mask("NeovimX bleibt", { keep = { "Neovim" } })
    H.eq(masked, "NeovimX bleibt", "a keep word only matches as a whole word")
    masked = mask.mask("Escaped \\`x\\` bleibt")
    H.eq(masked, "Escaped \\`x\\` bleibt", "an escaped backtick opens no span")
  end

  -- the placeholder is ASCII (spike: U+27E6/U+27E7 came back as `?1?` on Windows curl) -------------
  do
    local masked = mask.mask("a `b` c [d](e) f <g> h &i; j {#k} l https://m.n/o p")
    H.ok(not masked:find("[\128-\255]"), "the masked text of an ASCII source has no non-ASCII byte")
    H.ok(masked:find("{1}", 1, true), "and the placeholders have the form {n}")
  end

  -- has_text --------------------------------------------------------------------------------------
  do
    H.ok(mask.has_text("Hallo {1}"))
    H.ok(not mask.has_text("{1}"), "only a placeholder: nothing to translate")
    H.ok(
      not mask.has_text("{1} {2} 2024 - ."),
      "placeholders, digits and punctuation: nothing to translate"
    )
    H.ok(mask.has_text("\228\182"), "a non-ASCII letter is text")
  end

  -- check: the gate -----------------------------------------------------------------------------------
  do
    local _, mk = mask.mask("a [b](c) `d`")
    H.eq(#mk.toks, 3)
    H.ok(mask.check("x {1}y{2} {3}", mk), "complete")
    local ok, err = mask.check("x {1}y{2}", mk)
    H.ok(not ok and err:find("2 of 3"), "a lost placeholder is refused: " .. tostring(err))
    ok = mask.check("x {1}y{2} {3} {3}", mk)
    H.ok(not ok, "a repeated placeholder is refused")
    ok = mask.check("x {1}y{2} {9}", mk)
    H.ok(not ok, "an unknown placeholder is refused")
    ok, err = mask.check("x {2}y{1} {3}", mk)
    H.ok(not ok and err:find("halves"), "the halves of a link may not swap places")
  end

  -- normalize: what engines do to braces ----------------------------------------------------------------
  do
    H.eq(mask.normalize("a { 1 } b"), "a {1} b", "spaces inside a placeholder")
    H.eq(
      mask.normalize("a \239\189\1551\239\189\157 b"),
      "a {1} b",
      "fullwidth braces (CJK targets)"
    )
    -- (a loop of `find` since the slicer may yield in it: the same answers as the `gsub` it replaced)
    H.eq(mask.normalize("{1}{ 2}{3 }x{\t4\n}"), "{1}{2}{3}x{4}", "every placeholder, at every edge")
    H.eq(mask.normalize("{ a } { } {12"), "{ a } { } {12", "what is no placeholder stays")
    local plain = "nothing to change {1} here"
    H.eq(mask.normalize(plain), plain)
    H.eq(
      mask.normalize("\239\189\155 2 }\239\189\157"),
      "{2}}",
      "a fullwidth brace and a blank in one placeholder"
    )
  end

  -- unmask --------------------------------------------------------------------------------------------------
  do
    local _, mk = mask.mask("a `x%1` b")
    H.eq(mask.unmask("so {1} da", mk), "so `x%1` da", "a % in the protected text is not a pattern")
    H.eq(
      mask.unmask("{0} {1} {2} {01}", mk),
      "{0} `x%1` {2} `x%1`",
      "a number without a placeholder stays"
    )
    H.eq(mask.unmask("{1}{1}", mk), "`x%1``x%1`", "next to each other")
    H.eq(mask.unmask("ohne", mk), "ohne")
    H.eq(mask.unmask("{ 1 } {", mk), "{ 1 } {")
  end

  -- has_text: a placeholder never holds a letter (no copy without them first) ------------------------
  for _, t in ipairs({ "{1}", "{1}{2} 3", "{12}a", "\195\164{1}", "", "{x}" }) do
    H.eq(
      mask.has_text(t),
      (t:gsub("{%d+}", "")):find("[%a\128-\255]") ~= nil,
      "has_text as with the placeholders cut out: " .. t
    )
  end

  -- bare addresses: the e-mail and the `www.` ranges are merged in order -------------------------------
  do
    local masked, mk = mask.mask("x@a.de www.b.de/p y@c.org www.d.de z@e.net")
    H.eq(masked, "{1} {2} {3} {4} {5}", "both kinds, interleaved")
    H.eq(table.concat(mk.toks, ","), "x@a.de,www.b.de/p,y@c.org,www.d.de,z@e.net")
    masked, mk = mask.mask("www.x@a.de und mehr")
    H.eq(masked, "{1} und mehr", "an address in an address: one of them, whole")
    H.eq(mk.toks[1], "www.x@a.de")
  end

  -- bare e-mail and www addresses are linked by the previewer: masked whole ------------------
  do
    local masked, mk = mask.mask("Mail an john.doe@example.com und www.example.com/a. Ende")
    H.eq(masked, "Mail an {1} und {2}. Ende")
    H.eq(mk.toks[1], "john.doe@example.com")
    H.eq(mk.toks[2], "www.example.com/a")
    masked, mk = mask.mask("[x@y.de](mailto:x@y.de) und `a@b.cc` und Hallo@Welt")
    H.eq(
      masked,
      "{1}{2}{3} und {4} und Hallo@Welt",
      "an address in a link text, a span or half an address"
    )
    H.eq(mask.unmask(masked, mk), "[x@y.de](mailto:x@y.de) und `a@b.cc` und Hallo@Welt")
    masked = mask.mask("info@example.com")
    H.eq(masked, "{1}", "an address alone is a unit with nothing to translate")
    masked, mk = mask.mask("Mail an a@x_y.com und b@a_b.x.example, Ende")
    H.eq(masked, "Mail an {1} und {2}, Ende", "`_` in a domain label is part of the address")
    H.eq(mk.toks[1], "a@x_y.com")
    H.eq(mk.toks[2], "b@a_b.x.example")
  end

  -- Linear time, measured against the machine ------------------------------------------------
  -- A fixed wall-clock budget turns red on a slow or busy CI runner (macOS took 2.4 s for a case
  -- that needs 0.2 s here). So the budget is relative, and its reference is the same case at an
  -- eighth of its length: it goes through the same code, so whatever slows the masking slows it,
  -- too. (A `gsub` pass as the reference missed exactly that: it is C code, takes 3 ms with or
  -- without the JIT compiler, while the unclosed brackets take 0.05 s with it and 0.25 s without.)
  -- Linear work takes 8 times as long as the reference, quadratic work 64 times; a case may take
  -- LINEAR_SLACK * 8 times as long (never less than 2 s). One measurement can be hit by a load
  -- spike: the best of three counts. Without the scan budget the unclosed brackets take 12 s
  -- under the test runner instead of 0.2 s.
  -- What is measured is the processor time of this process, not the clock on the wall: the test
  -- runner works without the JIT compiler, and at low priority beside other busy processes
  -- the same 6 s of work took 6 s or more than 60 s. (On Windows `os.clock` is the wall clock.)
  -- The runner's limit for a file is wall time all the same, so the cases are no larger than
  -- they have to be to tell quadratic work.
  local SHRINK = 8
  local LINEAR_SLACK = 3
  local MIN_BUDGET = 2
  -- No further run after this many seconds on the wall: a spec file is stopped after 60 s, and
  -- then does not name the case.
  local RETRY_SECONDS = 15

  ---Seconds of processor time to mask and unmask `text`.
  ---@param text string
  ---@return number seconds, string masked, table mk
  local function elapsed(text)
    local t0 = os.clock()
    local masked, mk = mask.mask(text)
    local back = mask.unmask(masked, mk)
    local t = os.clock() - t0
    H.eq(back, text, "the text still comes back whole")
    return t, masked, mk
  end

  ---Whether the time `measure` reports grows linearly from `n / SHRINK` to `n`.
  ---@param measure fun(n: integer): number  seconds for a case of size `n`
  ---@param n integer
  ---@return boolean ok, number best, number budget
  local function grows_linearly(measure, n)
    local best, budget, started = math.huge, MIN_BUDGET, vim.uv.hrtime()
    for _ = 1, 3 do
      local reference = measure(math.floor(n / SHRINK))
      budget = math.max(MIN_BUDGET, LINEAR_SLACK * SHRINK * reference)
      local t = measure(n)
      best = math.min(best, t)
      -- in budget, or no time left for another run
      if best < budget or (vim.uv.hrtime() - started) / 1e9 > RETRY_SECONDS then
        break
      end
    end
    return best < budget, best, budget
  end

  ---Assert that the case is masked in linear time; returns the masked text and the mask of `n`.
  ---@param label string
  ---@param n integer
  ---@param build fun(n: integer): string  the text of the case at size `n`
  ---@return string masked, table mk
  local function linear(label, n, build)
    local masked, mk
    local ok, best, budget = grows_linearly(function(size)
      local t
      t, masked, mk = elapsed(build(size))
      return t
    end, n)
    H.ok(ok, ("%s (%.2f s, budget %.2f s)"):format(label, best, budget))
    if not ok then
      -- the next cases would only run into the time limit of the spec file and hide this one
      error(label .. ": not linear, the remaining checks of this file are skipped", 0)
    end
    return masked, mk
  end

  ---A case that is `unit` repeated `n` times between `head` and `tail`.
  local function run_of(unit, head, tail)
    return function(n)
      return (head or "") .. string.rep(unit, n) .. (tail or "")
    end
  end

  -- the check itself, with played times: a machine that masks 5, 12 or 50 times slower than the
  -- 0.05 s of the unclosed brackets is no finding, quadratic work is one on any machine --------
  do
    for _, slower in ipairs({ 1, 5, 12, 50 }) do
      H.ok((grows_linearly(function(n)
        return slower * 0.05 * n / 15000
      end, 15000)), ("linear work on a machine %d times slower"):format(slower))
      H.falsy((grows_linearly(function(n)
        return slower * 5 * (n / 15000) ^ 2
      end, 15000)), ("quadratic work on a machine %d times slower"):format(slower))
    end
    local runs = 0
    H.ok((grows_linearly(function(n)
      runs = runs + 1
      return (runs == 2 and 10 or 1) * n / 15000
    end, 15000)), "one load spike is no finding: the best run counts")
  end

  -- look-ahead is bounded: a line of unclosed brackets or parentheses is linear -----
  do
    linear("unclosed brackets", 8000, run_of("[a "))
    linear("unclosed destinations", 8000, run_of("[a]("))
    linear("unmatched backtick runs", 40000, run_of("`` `"))
    local masked = mask.mask("[Text](a.md) und [Mehr](b.md)")
    H.eq(masked, "{1}Text{2} und {3}Mehr{4}", "ordinary links are not affected by the budget")
  end
  -- A look-ahead that was cut off is reported, and an address needs no quadratic scan --
  do
    local _, mk = mask.mask(string.rep("[a ", 15000))
    H.ok(mk.degraded, "a unit that used up the scan budget is marked degraded")
    _, mk = mask.mask("Ein [Link](a.md) und `Code` im Text.")
    H.falsy(mk.degraded, "an ordinary unit is not")

    linear("a long word before an address", 60000, run_of("a", "", " mail me@example.org"))
    linear(
      "an address next to a data URI",
      30000,
      run_of("QUJD", "mail me@example.org ![x](data:image/png;base64,", ")")
    )
    local masked = mask.mask("Mail an max.muster@example.org oder _x@y.de, ok")
    H.eq(
      masked,
      "Mail an {1} oder {2}, ok",
      "an address is masked, one behind a word character is not"
    )
  end
  -- Many addresses, many comment openers: the search for the next special character and for
  -- `-->` is not repeated to the end of the unit once per address / opener -------------
  do
    local masked, m =
      linear("12000 addresses and no other special character", 12000, run_of("foo@bar.com "))
    H.eq(#m.toks, 12000, "every address is masked")
    H.eq(masked:sub(1, 12), "{1} {2} {3} ", "and in order")
    linear("30000 unclosed comment openers", 30000, run_of("<!-- ", "Wort "))
    linear(
      "comment openers whose `-->` lies beyond the link text",
      20000,
      run_of("<!-- ", "Wort [", "](a.md) -->")
    )
    masked = mask.mask("a <!-- note --> b <!-- c --> d")
    H.eq(masked, "a {1} b {2} d", "closed comments are still masked, each by its own `-->`")
    masked = mask.mask("[x <!-- y](a.md) -->")
    H.eq(masked, "{1}x <!-- y{2} -->", "a comment that closes beyond the link text is not taken")
  end
  -- The end of a bare address, the match of a tag and of a footnote reference are linear, too:
  -- no gsub that restarts at every byte of a run of punctuation, no pattern that backtracks
  -- over a name, no search to the end of the run once per candidate ----------------------------
  do
    local cases = {
      { "`www.` address, a run of `)`, a letter", 40000, ")", "www.a.b", "x" },
      { "URL, a run of `)`, a letter", 40000, ")", "https://a.b/", "x" },
      { "URL, a run of `:`, a letter", 50000, ":", "Text https://example.com/", "x" },
      { "`https://` and a run of dots", 50000, ".", "https://", "x" },
      { "`www.a.` and a run of dots", 50000, ".", "www.a.", "x" },
      { "`<`, a long name, no `>`", 40000, "a", "<" },
      { "`</`, a long name, no `>`", 40000, "a", "</" },
      { "`<a:a:a:...`", 20000, ":a", "<a" },
      { "many `https://` in the text of a link", 8000, "https://", "[", "](x)" },
      { "many `[^a` and no `]`", 20000, "[^a" },
      { "many `[^` and no `]`", 30000, "[^" },
    }
    for _, c in ipairs(cases) do
      linear(c[1], c[2], run_of(c[3], c[4], c[5]))
    end

    -- the trim of the sentence punctuation is what it was
    local masked, m = mask.mask("Siehe https://example.org/a.), und www.example.com/b?! Ende")
    H.eq(masked, "Siehe {1}.), und {2}?! Ende")
    H.eq(m.toks[1], "https://example.org/a")
    H.eq(m.toks[2], "www.example.com/b")
    masked = mask.mask("Nur http://x und https:// sind keine Adressen")
    H.eq(masked, "Nur http://x und https:// sind keine Adressen", "a scheme alone is no address")

    -- an address at the end of the text of a link is the visible address: masked, not
    -- left to an engine (and not counted as the source's own when its answer is checked)
    masked, m = mask.mask("Mehr unter [https://example.com](https://example.com) Danke.")
    H.eq(masked, "Mehr unter {1}{2}{3} Danke.")
    H.eq(m.toks[2], "https://example.com")
    H.eq(m.toks[3], "](https://example.com)")
    masked, m = mask.mask("[www.example.com](https://example.com)")
    H.eq(masked, "{1}{2}{3}")
    H.eq(m.toks[2], "www.example.com")
    masked, m = mask.mask("[Siehe https://a.b/c.](x.md)")
    H.eq(masked, "{1}Siehe {2}.{3}", "the dot of the sentence is not part of the address")
    H.eq(m.toks[2], "https://a.b/c")
    masked = mask.mask("[www.a.](x.md)")
    H.eq(masked, "{1}www.a.{2}", "a `www.` that is too short is no address, also at the end")
    masked = mask.mask("[Text www.example.com/a. und mehr](x.md)")
    H.eq(masked, "{1}Text {2}. und mehr{3}", "an address inside the text is as before")

    -- tags
    masked = mask.mask('Ein <a href="x">Link</a> und <b> fett </b>, a <b und <i> kursiv, a < b.')
    H.eq(
      masked,
      "Ein {1}Link{2} und {3} fett {4}, a <b und {5} kursiv, a < b.",
      "a tag is taken up to its first `>`, a `<` inside it ends the try"
    )
    masked = mask.mask("<a:b-c> und <1> und </ x>")
    H.eq(masked, "{1} und <1> und </ x>", "a name starts with a letter")

    -- footnote references
    masked = mask.mask("Eine [^a b] und [^] und [^x] Ende")
    H.eq(masked, "Eine [^a b] und [^] und {1} Ende", "a label has no white space and is not empty")
    masked = mask.mask("[^a [^b] c [^d]")
    H.eq(masked, "[^a {1} c {2}", "the remembered end of a label is not used for a later one")
  end
end
