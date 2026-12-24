-- TESTS/spell_cspell_sidecar_trust_spec.lua — node/cspell_server.js and the configuration of the checked file's project:
-- what cspell-lib is told without and with "trust", per version, and that a check with errors is no clean one.
-- node runs for real; cspell-lib is a stand-in that answers with the settings it was given.

return function(H)
  if vim.fn.executable("node") ~= 1 then
    print("n/a  node is not installed")
    return
  end
  local root, cleanup = H.fixture("cspell-sidecar-trust")
  local LOADER = [[
let trusted = true;
export const getDefaultConfigLoader = () => ({ setIsTrusted(v) { trusted = v; } });
]]
  local LIB = [[
export const getDefaultSettings = async () => ({});
export const mergeSettings = (a, b) => ({ ...a, ...b });
export async function spellCheckDocument(doc, _options, settings) {
  if (doc.text === "broken") return { issues: [], checked: false, errors: [new Error("not usable")] };
  const state = [typeof trusted === "undefined" ? "-" : trusted, settings.noConfigSearch === true];
  return { issues: [{ offset: 0, text: state.join(" "), suggestions: [] }], errors: undefined };
}
]]

  ---Ask the sidecar with a stand-in of `version`.
  ---@return table[] answers the ready line, then one per request
  local function ask(name, version, with_loader, requests)
    local dir = root .. "/" .. name
    vim.fn.mkdir(dir .. "/dist", "p")
    vim.fn.writefile(
      { vim.json.encode({ type = "module", version = version }) },
      dir .. "/package.json"
    )
    vim.fn.writefile(
      vim.split((with_loader and LOADER or "") .. LIB, "\n"),
      dir .. "/dist/index.js"
    )
    local lines = {}
    for i, req in ipairs(requests) do
      req.id = i
      lines[i] = vim.json.encode(req)
    end
    local run = vim
      .system(
        { "node", vim.fn.getcwd() .. "/node/cspell_server.js", dir .. "/dist/index.js" },
        { stdin = table.concat(lines, "\n") .. "\n", text = true }
      )
      :wait(20000)
    local answers = {}
    for line in (run.stdout or ""):gmatch("[^\n]+") do
      answers[#answers + 1] = vim.json.decode(line)
    end
    H.eq(#answers, #requests + 1, name .. ": every request is answered " .. (run.stderr or ""))
    return answers
  end

  local ok, err = pcall(function()
    for _, case in ipairs({
      -- name, version, has the loader, ready line, "trusted noConfigSearch" without trust
      { "current", "10.7.0", true, "data", "false false" },
      { "first-safe", "10.1.1", true, "data", "false false" },
      { "before", "10.1.0", true, "none", "false true" },
      { "first-loader", "8.3.0", true, "none", "false true" },
      { "unknown", "next", true, "none", "false true" },
      { "old", "8.2.4", false, "none", "- true" },
    }) do
      local name, version, with_loader, config, state = unpack(case)
      local got = ask(name, version, with_loader, {
        { text = "a" },
        { text = "a", trust = false },
        { text = "a", trust = true },
        { text = "a" },
      })
      H.eq(got[1].config, config, name .. ": the ready line")
      H.eq(got[2].issues[1].word, state, name .. ": a request that says nothing")
      H.eq(got[3].issues[1].word, state, name .. ": trust off")
      local on = with_loader and "true false" or "- false"
      H.eq(got[4].issues[1].word, on, name .. ": trust on")
      H.eq(got[5].issues[1].word, state, name .. ": and off again")
    end
    local got = ask("errors", "10.7.0", true, { { text = "broken" } })
    H.eq(got[2].issues, nil, "a check with errors has no issues list")
    H.contains(got[2].error, "not usable", "but the reason")
  end)
  cleanup()
  H.ok(ok, tostring(err))
end
