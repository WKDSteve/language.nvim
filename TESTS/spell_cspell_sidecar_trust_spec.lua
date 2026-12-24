-- TESTS/spell_cspell_sidecar_trust_spec.lua — node/cspell_server.js and the configuration of the checked file's project:
-- cspell-lib looks for it only with "trust", a check with errors is no clean one.
-- node runs for real; cspell-lib is a stand-in that answers with the settings it was given.

return function(H)
  if vim.fn.executable("node") ~= 1 then
    print("n/a  node is not installed")
    return
  end
  local root, cleanup = H.fixture("cspell-sidecar-trust")
  local LIB = [[
export const getDefaultSettings = async () => ({ own: "kept" });
export const mergeSettings = (a, b) => ({ ...a, ...b });
export async function spellCheckDocument(doc, _options, settings) {
  if (doc.text === "broken") return { issues: [], checked: false, errors: [new Error("not usable")] };
  const text = `${settings.noConfigSearch === true} ${settings.language} ${settings.own}`;
  return { issues: [{ offset: 0, text, suggestions: [] }], errors: undefined };
}
]]

  ---Ask the sidecar.
  ---@return table[] answers the ready line, then one per request
  local function ask(name, requests)
    local dir = root .. "/" .. name
    vim.fn.mkdir(dir .. "/dist", "p")
    vim.fn.writefile({ vim.json.encode({ type = "module" }) }, dir .. "/package.json")
    vim.fn.writefile(vim.split(LIB, "\n"), dir .. "/dist/index.js")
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
    local got = ask("trust", {
      { text = "a" },
      { text = "a", trust = false },
      { text = "a", trust = true },
      { text = "a" },
    })
    H.eq(got[2].issues[1].word, "true en kept", "a request that says nothing: no search")
    H.eq(got[3].issues[1].word, "true en kept", "trust off: no search")
    H.eq(got[4].issues[1].word, "false en kept", "trust on: cspell-lib searches")
    H.eq(got[5].issues[1].word, "true en kept", "and off again")
    got = ask("errors", { { text = "broken" } })
    H.eq(got[2].issues, nil, "a check with errors has no issues list")
    H.contains(got[2].error, "not usable", "but the reason")
  end)
  cleanup()
  H.ok(ok, tostring(err))
end
