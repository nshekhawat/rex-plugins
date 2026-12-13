-- Explain's options and prompt building. Pure Lua, no Rex calls, so the tests
-- can run it anywhere.

local M = {}

-- What each built-in prompt asks. {selection} is the selected text, {output}
-- the end of the pane's output, {cwd} the pane's folder, and {question} what
-- was typed for "Ask About Selection".
M.PROMPTS = {
  explain = {
    title = "Explain Selection", order = 1,
    prompt = "Explain this text from my terminal. Say what it means, what likely caused it, and what to do next. Be brief.\n\n{selection}",
  },
  why_failed = {
    title = "Why Did This Fail", order = 2,
    prompt = "This failed in my terminal. Find the cause and give the fix. Be brief.\n\nThe failure:\n{selection}\n\nWorking directory: {cwd}\n\nRecent terminal output:\n{output}",
  },
  regex = {
    title = "Turn into Regex", order = 3,
    prompt = "Write a regular expression that matches lines like these, and lines that differ only in their variable parts. Give the regex first, then one line on what each part matches.\n\n{selection}",
  },
  summarize = {
    title = "Summarize", order = 4,
    prompt = "Summarize this terminal output: what happened, what went wrong if anything, and the numbers that matter. Use a few short bullets.\n\n{selection}",
  },
}

M.ASK = "Answer this question about text from my terminal. Be brief.\n\nQuestion: {question}\n\n{selection}"

M.defaults = {
  agents = {},       -- name = command, such as { "claude", "-p" }; the prompt goes to its stdin, or replaces a "{prompt}" argument
  agent = nil,       -- the agent to use; may be left out when there is only one
  prompts = {},      -- name = { title =, prompt =, agent = }, or false to remove a built-in one
  ask = true,        -- add "Ask About Selection…", which asks for a question first
  keys = {},         -- shortcuts by prompt name, plus "ask"
  lines = 80,        -- pane output lines given to prompts that use {output}
  bounds = { 0.12, 0.08, 0.76, 0.8 }, -- the floating pane, as x, y, width, height fractions of the window
}

local function fail(message) error("explain: " .. message, 0) end

local function sorted_keys(t)
  local names = {}
  for k in pairs(t) do names[#names + 1] = tostring(k) end
  table.sort(names)
  return names
end

local function expect(name, value, kind)
  if type(value) ~= kind then fail(name .. " must be a " .. kind .. ", not " .. type(value)) end
end

local function check_command(name, argv)
  expect(name, argv, "table")
  if #argv == 0 then fail(name .. " is empty") end
  for _, arg in ipairs(argv) do
    if type(arg) ~= "string" then fail(name .. " must be a list of strings, such as { \"claude\", \"-p\" }") end
  end
end

local function check_agent_name(where, name, agents)
  if not agents[name] then
    local known = sorted_keys(agents)
    fail(where .. " is \"" .. tostring(name) .. "\", which isn't in agents"
      .. (#known > 0 and (". Agents are: " .. table.concat(known, ", ")) or ""))
  end
end

--- Returns the full configuration for `opts`, or raises a readable error.
function M.build(opts)
  opts = opts or {}
  expect("setup's argument", opts, "table")
  local cfg = {}
  for k, v in pairs(M.defaults) do cfg[k] = v end
  for k, v in pairs(opts) do
    if M.defaults[k] == nil and k ~= "agent" then
      fail("unknown option \"" .. tostring(k) .. "\". Options are: agent, " .. table.concat(sorted_keys(M.defaults), ", "))
    end
    cfg[k] = v
  end

  expect("agents", cfg.agents, "table")
  for name, argv in pairs(cfg.agents) do check_command("agents." .. tostring(name), argv) end
  if cfg.agent ~= nil then
    expect("agent", cfg.agent, "string")
    check_agent_name("agent", cfg.agent, cfg.agents)
  else
    local names = sorted_keys(cfg.agents)
    if #names == 1 then cfg.agent = names[1] end
  end

  expect("prompts", cfg.prompts, "table")
  local prompts = {}
  for name, p in pairs(M.PROMPTS) do prompts[name] = p end
  for name, p in pairs(cfg.prompts) do
    local where = "prompts." .. tostring(name)
    if type(name) ~= "string" or not name:match("^[%w_]+$") then
      fail(where .. ": a prompt's name may only hold letters, digits and _")
    end
    if p == false then
      prompts[name] = nil
    else
      expect(where, p, "table")
      local base = M.PROMPTS[name] or {}
      local merged = {}
      for k, v in pairs(base) do merged[k] = v end
      for k, v in pairs(p) do merged[k] = v end
      if type(merged.title) ~= "string" then fail(where .. " needs title = \"...\"") end
      if type(merged.prompt) ~= "string" then fail(where .. " needs prompt = \"...\"") end
      if merged.agent ~= nil then check_agent_name(where .. ".agent", merged.agent, cfg.agents) end
      prompts[name] = merged
    end
  end
  cfg.prompts = prompts

  expect("ask", cfg.ask, "boolean")
  expect("keys", cfg.keys, "table")
  for name, key in pairs(cfg.keys) do
    if not prompts[name] and not (name == "ask" and cfg.ask) then
      fail("keys." .. tostring(name) .. " isn't a prompt. Use one of: " .. table.concat(M.names(cfg), ", ")
        .. (cfg.ask and ", ask" or ""))
    end
    expect("keys." .. name, key, "string")
  end

  expect("lines", cfg.lines, "number")
  if cfg.lines < 1 then fail("lines must be 1 or more") end

  expect("bounds", cfg.bounds, "table")
  local x, y, w, h = cfg.bounds[1], cfg.bounds[2], cfg.bounds[3], cfg.bounds[4]
  for _, v in ipairs({ x, y, w, h }) do
    if type(v) ~= "number" or v < 0 or v > 1 then fail("bounds must be four numbers between 0 and 1: x, y, width, height") end
  end
  if #cfg.bounds ~= 4 or w == 0 or h == 0 or x + w > 1 or y + h > 1 then
    fail("bounds must fit inside the window: x + width and y + height can't pass 1")
  end
  return cfg
end

--- Prompt names in palette order: built-in ones first, then the rest by name.
function M.names(cfg)
  local names = sorted_keys(cfg.prompts)
  table.sort(names, function(a, b)
    local oa, ob = cfg.prompts[a].order or math.huge, cfg.prompts[b].order or math.huge
    if oa ~= ob then return oa < ob end
    return a < b
  end)
  return names
end

local function fenced(text)
  text = (text or ""):gsub("%s+$", "")
  local fence = "```"
  while text:find(fence, 1, true) do fence = fence .. "`" end
  return fence .. "\n" .. text .. "\n" .. fence
end

--- Fills a prompt template. Text from the terminal is fenced so the agent
-- reads it as data. A template without {selection} gets the selection at the end.
function M.render(template, values)
  local used = false
  local text = template:gsub("{(%a+)}", function(name)
    if name == "selection" then used = true return fenced(values.selection) end
    if name == "output" then return fenced(values.output) end
    if name == "cwd" then return values.cwd or "" end
    if name == "question" then return values.question or "" end
  end)
  if not used then text = text .. "\n\n" .. fenced(values.selection) end
  return text
end

--- Whether a template reads the pane, so the pane is only read when needed.
function M.wants_output(p)
  return p.prompt:find("{output}", 1, true) ~= nil
end

--- A short preview of the selection for the pane's header line.
function M.preview(text)
  text = (text or ""):gsub("^%s+", ""):gsub("%s+$", "")
  local count = 0
  for _ in (text .. "\n"):gmatch("[^\n]*\n") do count = count + 1 end
  local first = text:match("^[^\n]*"):gsub("%s+$", ""):gsub("%s+", " ")
  if #first > 60 then first = first:sub(1, 57) .. "..." end
  return first, count
end

return M
