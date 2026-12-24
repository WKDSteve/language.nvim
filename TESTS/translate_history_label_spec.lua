-- TESTS/translate_history_label_spec.lua — the one-line label of a history entry is cut between characters.

return function(H)
  local label = require("language.translate.history").label({
    input = { "x" .. ("ü"):rep(60) },
    output = { ("ß"):rep(40) },
    target = "EN",
  })
  H.eq(
    label,
    "[EN] x" .. ("ü"):rep(38) .. "… → " .. ("ß"):rep(40),
    "39 characters and the ellipsis; 40 characters fit"
  )
end
