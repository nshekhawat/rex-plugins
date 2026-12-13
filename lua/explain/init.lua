-- Explain for Rex: ask an agent about text you selected in a terminal.
--
--   require("explain").setup{
--     agents = { claude = { "claude", "-p" } },
--     keys = { explain = "cmd+shift+e" },
--   }
--
-- Each prompt becomes a palette action, "Explain: <title>". The action reads
-- the clipboard (select text, copy it), builds the prompt, and runs the agent
-- in a floating pane, which shows the answer as the agent prints it.
--
-- This file talks to Rex. core.lua holds the options and builds prompts, and
-- run.sh runs the agent inside the pane. docs/explain.md describes every option.

local core = require("explain.core")

local M = {}

local TERMINAL = "com.superlogical.terminal"
local SHELL = "com.superlogical.terminal.shell"
local HOME = os.getenv("HOME") or ""

local config = core.build()

-- run.sh sits beside this file. Rex names chunks after their file, relative
-- to the config folder; the fallback is where install.sh links the plugin.
local function here()
  local config_dir = os.getenv("REX_CONFIG_DIR")
    or ((os.getenv("XDG_CONFIG_HOME") or (HOME .. "/.config")) .. "/rex")
  local source = debug and debug.getinfo and debug.getinfo(1, "S").source or ""
  local dir = source:match("^@(.*)/[^/]*$")
  if not dir then return config_dir .. "/explain" end
  if dir:sub(1, 1) ~= "/" then dir = config_dir .. "/" .. dir:gsub("^%./", "") end
  return dir
end
local RUNNER = here() .. "/run.sh"

-- The Rex server may have been started by the app with a short PATH, so
-- commands are found by looking in the usual places as well.
local SEARCH = {}
for dir in (os.getenv("PATH") or ""):gmatch("[^:]+") do SEARCH[#SEARCH + 1] = dir end
for _, dir in ipairs({ "/opt/homebrew/bin", "/usr/local/bin", HOME .. "/.local/bin", HOME .. "/.bun/bin",
                       HOME .. "/.npm-global/bin", "/usr/bin", "/bin" }) do
  SEARCH[#SEARCH + 1] = dir
end

local function find_command(name)
  if name:find("/", 1, true) then return name end
  for _, dir in ipairs(SEARCH) do
    local f = io.open(dir .. "/" .. name)
    if f then f:close() return dir .. "/" .. name end
  end
  return nil
end

local function url_to_path(pwd)
  local path = pwd:match("^file://[^/]*(/.*)$")
  if not path then return pwd end
  return (path:gsub("%%(%x%x)", function(hex) return string.char(tonumber(hex, 16)) end))
end

local function pane_cwd(ctx)
  local reported = rex.block.call(TERMINAL, "pwd", { block_id = ctx.block_id })
  if reported and reported.pwd and reported.pwd ~= "" then return url_to_path(reported.pwd) end
  return HOME
end

local function pane_output(ctx)
  local screen = rex.block.call(TERMINAL, "format",
    { block_id = ctx.block_id, format = "text", trim = true, unwrap = true })
  local lines = {}
  for line in ((screen and screen.content or "") .. "\n"):gmatch("(.-)\r?\n") do lines[#lines + 1] = line end
  return table.concat(lines, "\n", math.max(1, #lines - config.lines + 1), #lines)
end

local function clipboard()
  local r = rex.exec({ "/usr/bin/pbpaste" }, { timeout = 5 })
  return r and r.ok and r.stdout or ""
end

-- Situations that aren't errors get a row in the palette that says what to
-- do, instead of an "Action failed" alert.
local function notice(title, subtitle)
  rex.ui.pick{ title = "Explain", items = { { id = "ok", title = title, subtitle = subtitle, icon = "star" } } }
end

local function choose_agent()
  local names = {}
  for name in pairs(config.agents) do names[#names + 1] = name end
  table.sort(names)
  if #names == 0 then
    notice("Explain has no agent yet",
      "Add one to the explain setup in ~/.config/rex/init.lua, such as agents = { claude = { \"claude\", \"-p\" } }")
    return nil
  end
  local rows = {}
  for i, name in ipairs(names) do
    rows[i] = { id = name, title = name, subtitle = table.concat(config.agents[name], " "), icon = "terminal" }
  end
  return rex.ui.pick{ title = "Ask which agent?", placeholder = "Filter agents", items = rows }
end

local function run(ctx, p, question_needed)
  if ctx.server ~= nil then
    return notice("Explain works in sessions on this Mac",
      "This pane is on another machine, where the agent and the copied text aren't.")
  end

  local question
  if question_needed then
    question = rex.ui.input{ title = "Ask about the selection", placeholder = "What does this mean?",
                             confirm = "Ask" }
    if question == nil or question:match("^%s*$") then return end
  end

  local selection = clipboard()
  if selection:match("^%s*$") then
    return notice("Nothing selected", "Select text in a pane, copy it with Cmd+C, then run this again.")
  end

  local agent = p.agent or config.agent or choose_agent()
  if not agent then return end
  local argv = { find_command(config.agents[agent][1]) or config.agents[agent][1] }
  for i = 2, #config.agents[agent] do argv[i] = config.agents[agent][i] end

  local cwd = pane_cwd(ctx)
  local text = core.render(p.prompt, {
    selection = selection, cwd = cwd, question = question,
    output = core.wants_output(p) and pane_output(ctx) or nil,
  })

  local file = os.tmpname()
  local f = assert(io.open(file, "w"))
  f:write(text)
  f:close()

  local first, count = core.preview(selection)
  local header = p.title .. " · " .. agent .. " · \"" .. first .. "\"" ..
    (count > 1 and (" and " .. (count - 1) .. " more line" .. (count > 2 and "s" or "")) or "")
  local command = { "/bin/sh", RUNNER, file, header, "--" }
  for _, arg in ipairs(argv) do command[#command + 1] = arg end

  local b = config.bounds
  local _, err = rex.session.new_layer{
    session_id = ctx.session_id,
    window_id = ctx.window_id,
    bounds = { b[1], b[2], b[3], b[4] },
    focus = true,
    layout = rex.layout.block{ flavor = SHELL, label = "Explain: " .. p.title,
      options = { command = command, cwd = cwd, exit = { on_completion = false } } },
  }
  if err ~= nil then
    os.remove(file)
    error("Explain couldn't open its pane: " .. tostring(err), 0)
  end
end

--- Call once from ~/.config/rex/init.lua. Every option is optional, but
-- Explain needs at least one agent to ask.
function M.setup(opts)
  config = core.build(opts)

  for _, name in ipairs(core.names(config)) do
    local p = config.prompts[name]
    rex.action{
      name = "explain_" .. name,
      title = "Explain: " .. p.title,
      description = "Sends the text you copied to " .. (p.agent or config.agent or "an agent") ..
        " and shows the answer in a floating pane.",
      category = "Explain",
      keywords = "explain ai llm agent ask selection clipboard " .. name:gsub("_", " "),
      run = function(ctx) run(ctx, p, false) end,
    }
    if config.keys[name] then rex.bind(config.keys[name], "explain_" .. name) end
  end

  if config.ask then
    local p = { title = "Ask About Selection", prompt = core.ASK }
    rex.action{
      name = "explain_ask",
      title = "Explain: Ask About Selection…",
      description = "Asks for your question, then sends it with the text you copied to an agent.",
      category = "Explain",
      keywords = "explain ai llm agent ask question selection clipboard",
      run = function(ctx) run(ctx, p, true) end,
    }
    if config.keys.ask then rex.bind(config.keys.ask, "explain_ask") end
  end
end

-- Exposed for tests.
M._runner = RUNNER

return M
