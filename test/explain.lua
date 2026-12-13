-- Unit tests for explain/core.lua and explain/run.sh. Run with `make test`.

package.path = "lua/?.lua;lua/?/init.lua;" .. package.path

local core = require("explain.core")

local passed, failed = 0, 0

local function show(v)
  if type(v) ~= "table" then return tostring(v) end
  local parts = {}
  for k, x in pairs(v) do parts[#parts + 1] = tostring(k) .. "=" .. show(x) end
  table.sort(parts)
  return "{" .. table.concat(parts, ", ") .. "}"
end

local function check(name, got, want)
  if show(got) == show(want) then
    passed = passed + 1
  else
    failed = failed + 1
    print("FAIL " .. name .. "\n  got:  " .. show(got) .. "\n  want: " .. show(want))
  end
end

local function build_error(opts)
  local ok, err = pcall(core.build, opts)
  return ok and "no error" or err
end

-- Options

local cfg = core.build()
check("no agent by default", { cfg.agent, next(cfg.agents) }, {})
check("built-in prompts in order", core.names(cfg), { "explain", "why_failed", "regex", "summarize" })

cfg = core.build{ agents = { local_model = { "ollama", "run", "gemma" } } }
check("a single agent is the default", cfg.agent, "local_model")

cfg = core.build{ agents = { a = { "a" }, b = { "b" } } }
check("several agents and no choice leaves it open", cfg.agent, nil)

cfg = core.build{
  agents = { a = { "a" }, b = { "b" } }, agent = "b",
  prompts = { summarize = false, regex = { title = "Regex, please" },
              k8s = { title = "Explain Kubernetes Event", prompt = "Explain {selection}", agent = "a" } },
  keys = { explain = "cmd+shift+e", ask = "cmd+shift+k", k8s = "cmd+shift+8" },
}
check("prompts are added, changed, and removed", core.names(cfg), { "explain", "why_failed", "regex", "k8s" })
check("a changed prompt keeps its text", cfg.prompts.regex.prompt, core.PROMPTS.regex.prompt)
check("a changed prompt takes the new title", cfg.prompts.regex.title, "Regex, please")
check("built-ins aren't changed by a build", core.PROMPTS.regex.title, "Turn into Regex")

check("unknown option", build_error{ agnets = {} }:match('unknown option "agnets"') ~= nil, true)
check("agent must exist", build_error{ agents = { a = { "a" } }, agent = "claude" },
  'explain: agent is "claude", which isn\'t in agents. Agents are: a')
check("agent command must be strings", build_error{ agents = { a = "claude -p" } },
  "explain: agents.a must be a table, not string")
check("agent command can't be empty", build_error{ agents = { a = {} } }, "explain: agents.a is empty")
check("new prompt needs text", build_error{ prompts = { mine = { title = "Mine" } } }, 'explain: prompts.mine needs prompt = "..."')
check("prompt agent must exist", build_error{ prompts = { explain = { agent = "x" } } },
  'explain: prompts.explain.agent is "x", which isn\'t in agents')
check("key for unknown prompt", build_error{ keys = { explian = "x" } }:match("keys.explian isn't a prompt") ~= nil, true)
check("no ask key without ask", build_error{ ask = false, keys = { ask = "x" } }:match("keys.ask isn't a prompt") ~= nil, true)
check("bounds must fit", build_error{ bounds = { 0.5, 0, 0.6, 1 } }:match("must fit inside") ~= nil, true)
check("bounds must be numbers", build_error{ bounds = { 0, 0, "1", 1 } }:match("four numbers") ~= nil, true)

-- Prompts

check("selection is fenced", core.render("Explain:\n{selection}", { selection = "error: boom\n" }),
  "Explain:\n```\nerror: boom\n```")
check("selection is added when the template leaves it out", core.render("Explain", { selection = "x" }),
  "Explain\n\n```\nx\n```")
check("a fence in the selection gets a longer fence", core.render("{selection}", { selection = "a ``` b" }),
  "````\na ``` b\n````")
check("all placeholders", core.render("{question} in {cwd}: {selection} {output}",
  { question = "why?", cwd = "/src", selection = "s", output = "o" }), "why? in /src: ```\ns\n``` ```\no\n```")
check("unknown placeholders stay", core.render("{selection} {nope}", { selection = "s" }), "```\ns\n``` {nope}")
check("why_failed reads the pane", core.wants_output(core.PROMPTS.why_failed), true)
check("explain doesn't read the pane", core.wants_output(core.PROMPTS.explain), false)
check("preview", { core.preview("  first   line \nsecond\nthird\n") }, { "first line", 3 })
check("preview of a long line", (core.preview(string.rep("x", 80))), string.rep("x", 57) .. "...")

-- run.sh

local function sh(script)
  local p = io.popen(script)
  local out = p:read("*a")
  p:close()
  return out
end

local function runner(prompt, command)
  local file = os.tmpname()
  local f = io.open(file, "w")
  f:write(prompt)
  f:close()
  local out = sh("sh lua/explain/run.sh " .. file .. " Header -- " .. command .. " 2>&1")
  local gone = io.open(file) == nil
  return out, gone
end

local out, gone = runner("it's a \"test\" $HOME", "cat")
check("runner sends the prompt on stdin", out:find("it's a \"test\" $HOME\n", 1, true) ~= nil, true)
check("runner deletes the prompt file", gone, true)
check("runner says when it's done", out:find("done.", 1, true) ~= nil, true)
out = runner("two words", "printf '[%s]' {prompt}")
check("runner puts the prompt in place of {prompt}", out:find("[two words]", 1, true) ~= nil, true)
out = runner("x", "no-such-agent-here")
check("runner explains a missing command", out:find('"no-such-agent-here" was not found', 1, true) ~= nil, true)
out = runner("x", "false")
check("runner shows a failure", out:find("exited with status 1", 1, true) ~= nil, true)

print(string.format("explain: %d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
