-- TESTS/translate_answer_line_breaks_spec.lua — a line break inside an element of an engine's answer: the buffer calls
-- refuse such a line, so the translation was lost with an error out of a callback.

return function(H)
  local chunk = require("language.translate.chunk")
  local function answer(lines, result)
    local got
    chunk
      .wrap({
        name = "stub",
        limits = { max_bytes = 1000 },
        translate = function(_, _, _, _, cb)
          cb(true, result)
        end,
      })
      .translate(lines, "EN", nil, {}, function(ok, res)
        got = ok and table.concat(res, "|") or ("failed: " .. tostring(res))
      end)
    return got
  end
  H.eq(
    answer({ "eins zwei", "drei" }, { "one\ntwo", "three" }),
    "one two|three",
    "one element per sent line: each stays one line"
  )
  H.eq(
    answer({ "eins", "zwei" }, { "one\r\ntwo\n" }),
    "one|two",
    "the whole output in one string: a break separates lines"
  )
  H.eq(answer({ "a", "b" }, { "x ", "y" }), "x |y", "a line without a break is not touched")
end
