-- Options for Smart Links: their defaults, and checks that turn a mistake in
-- init.lua into a message that says what to fix. Pure Lua, no Rex calls.

local M = {}

M.KINDS = { "url", "port", "file", "dir", "issue", "commit", "container", "pod", "custom", "folder", "repo" }

-- Commands run in a new pane. {placeholders} are filled in per item.
M.COMMANDS = {
  commit    = { "git", "-c", "core.pager=less -+F -R", "show", "--stat", "--patch", "{sha}" },
  container = { "docker", "logs", "-f", "--tail", "200", "{id}" },
  pod       = { "kubectl", "logs", "-f", "--tail=200", "{pod}", "-n", "{namespace}" },
}

M.defaults = {
  editor = "auto",     -- an editor name, or { name =, argv = function(file), pane = bool }; "auto" picks an installed one
  editors = {},        -- more editors by name, to use in `editor` and `open_with`
  open_with = {},      -- editor per file extension, such as { png = "system", md = "zed" }
  browser = nil,       -- app name for links, such as "Firefox"; nil uses the default browser
  keys = {},           -- shortcuts: { open =, copy =, clipboard = }
  lines = 300,         -- how many lines from the bottom of the pane to scan
  split = "right",     -- where new panes open: "right", "down", "left", or "up"
  ratio = 0.5,         -- share of the space the new pane takes, between 0 and 1
  newest_first = true, -- list the lowest line on screen first
  disable = {},        -- kinds to leave out
  context = true,      -- also list the pane's own folder and repository, so the list is never empty
  commands = {},       -- replace the pane command for commit, container, or pod
  handlers = {},       -- replace what picking a kind does: { kind = function(item, ctx) }
  rules = {},          -- your own patterns
}

local function fail(message) error("smart_links: " .. message, 0) end

local function set_of(list)
  local set = {}
  for _, v in ipairs(list) do set[v] = true end
  return set
end

local function keys_of(t)
  local names = {}
  for k in pairs(t) do names[#names + 1] = tostring(k) end
  table.sort(names)
  return table.concat(names, ", ")
end

local function expect(name, value, kind)
  if type(value) ~= kind then fail(name .. " must be a " .. kind .. ", not " .. type(value)) end
end

local function check_editor(name, e)
  expect(name, e, "table")
  if type(e.name) ~= "string" or type(e.argv) ~= "function" then
    fail(name .. " needs name = \"...\" and argv = function(file) ... end")
  end
end

--- Returns the full configuration for `opts`, or raises a readable error.
function M.build(opts)
  opts = opts or {}
  expect("setup's argument", opts, "table")
  local cfg = {}
  for k, v in pairs(M.defaults) do cfg[k] = v end

  -- `key` and `copy_key` are the short way to write keys.open and keys.copy.
  local keys = {}
  for k, v in pairs(opts.keys or {}) do keys[k] = v end
  if opts.key then keys.open = opts.key end
  if opts.copy_key then keys.copy = opts.copy_key end

  for k, v in pairs(opts) do
    if k ~= "key" and k ~= "copy_key" then
      if M.defaults[k] == nil and k ~= "browser" then
        fail("unknown option \"" .. tostring(k) .. "\". Options are: browser, " .. keys_of(M.defaults) .. ", key, copy_key")
      end
      cfg[k] = v
    end
  end
  cfg.keys = keys

  for name in pairs(keys) do
    if not set_of({ "open", "copy", "clipboard" })[name] then
      fail("keys." .. tostring(name) .. " isn't a shortcut. Use open, copy, or clipboard")
    end
    expect("keys." .. name, keys[name], "string")
  end

  if type(cfg.editor) ~= "string" then check_editor("editor", cfg.editor) end
  expect("editors", cfg.editors, "table")
  for name, e in pairs(cfg.editors) do check_editor("editors." .. tostring(name), e) end
  expect("open_with", cfg.open_with, "table")
  for ext, e in pairs(cfg.open_with) do
    if type(e) ~= "string" then check_editor("open_with." .. tostring(ext), e) end
  end
  if cfg.browser ~= nil then expect("browser", cfg.browser, "string") end

  expect("lines", cfg.lines, "number")
  if cfg.lines < 1 then fail("lines must be 1 or more") end
  if not set_of({ "right", "down", "left", "up" })[cfg.split] then
    fail("split must be \"right\", \"down\", \"left\", or \"up\"")
  end
  expect("ratio", cfg.ratio, "number")
  if cfg.ratio <= 0 or cfg.ratio >= 1 then fail("ratio must be between 0 and 1") end
  expect("newest_first", cfg.newest_first, "boolean")
  expect("context", cfg.context, "boolean")

  local kinds = set_of(M.KINDS)
  expect("disable", cfg.disable, "table")
  for _, kind in ipairs(cfg.disable) do
    if not kinds[kind] then fail("disable: \"" .. tostring(kind) .. "\" isn't a kind. Kinds are: " .. table.concat(M.KINDS, ", ")) end
  end

  expect("commands", cfg.commands, "table")
  local commands = {}
  for name, argv in pairs(M.COMMANDS) do commands[name] = argv end
  for name, argv in pairs(cfg.commands) do
    if not M.COMMANDS[name] then fail("commands." .. tostring(name) .. " isn't used. Commands are: " .. keys_of(M.COMMANDS)) end
    expect("commands." .. name, argv, "table")
    if #argv == 0 then fail("commands." .. name .. " is empty") end
    for _, arg in ipairs(argv) do
      if type(arg) ~= "string" then fail("commands." .. name .. " must be a list of strings") end
    end
    commands[name] = argv
  end
  cfg.commands = commands

  expect("handlers", cfg.handlers, "table")
  for kind, fn in pairs(cfg.handlers) do
    if not kinds[kind] then fail("handlers." .. tostring(kind) .. " isn't a kind. Kinds are: " .. table.concat(M.KINDS, ", ")) end
    expect("handlers." .. kind, fn, "function")
  end

  expect("rules", cfg.rules, "table")
  for i, rule in ipairs(cfg.rules) do
    if type(rule) ~= "table" or type(rule.pattern) ~= "string" then
      fail("rules[" .. i .. "] needs pattern = \"...\"")
    end
    if not pcall(string.find, "", rule.pattern) then fail("rules[" .. i .. "].pattern isn't a valid Lua pattern") end
    if type(rule.url) ~= "string" and type(rule.run) ~= "function" then
      fail("rules[" .. i .. "] needs url = \"...\" or run = function(match, captures, ctx) ... end")
    end
  end

  return cfg
end

--- Fills a command's {placeholders}. An argument left with an empty
-- placeholder is dropped, along with the flag before it ("-n" "{namespace}").
function M.fill(argv, values)
  local out = {}
  for _, arg in ipairs(argv) do
    local missing = false
    local filled = arg:gsub("{([%w_]+)}", function(name)
      local value = values[name]
      if value == nil or value == "" then missing = true return "" end
      return tostring(value)
    end)
    if missing then
      local before = out[#out]
      if before and before:sub(1, 1) == "-" and not before:find("=", 1, true) then out[#out] = nil end
    else
      out[#out + 1] = filled
    end
  end
  return out
end

return M
