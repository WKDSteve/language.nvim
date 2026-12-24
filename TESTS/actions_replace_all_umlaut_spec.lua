-- TESTS/actions_replace_all_umlaut_spec.lua — replace_all_in_buffer() and letters outside ASCII: whole words only.

return function(H)
  H.tracked(function()
    local actions = require("language.spell.core.actions")
    local buf = vim.api.nvim_create_buf(false, true)
    local function run(line, from, word)
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { line })
      local ok, n = actions.replace_all_in_buffer(buf, from, word)
      H.ok(ok, tostring(n))
      return n .. ": " .. vim.api.nvim_buf_get_lines(buf, 0, -1, false)[1]
    end
    H.eq(
      run("Gr Größe Gr", "Gr", "Gruß"),
      "2: Gruß Größe Gruß",
      "not inside a word with an umlaut"
    )
    H.eq(run("eine Übnug.", "Übnug", "Übung"), "1: eine Übung.", "a word that starts with one")
    H.eq(run("das Menüü da", "Menüü", "Menü"), "1: das Menü da", "a word that ends with one")
    H.eq(
      run("„Hasu“ – Hasu…", "Hasu", "Haus"),
      "2: „Haus“ – Haus…",
      "quotes and dashes are no letters"
    )
    H.eq(run("xfoo foo foox foo_a", "foo", "b%1"), "2: xfoo b%1 foox b%1_a", "ASCII as before")
  end)
end
