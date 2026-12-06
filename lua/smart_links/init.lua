-- Smart Links for Rex: act on what's printed in a pane.
--
--   require("smart_links").setup{ editor = "vscode", key = "cmd+shift+o" }
--
-- Adds three actions to the command palette:
--   smart_links            pick something on screen and open it
--   smart_links_copy       pick something on screen and copy it
--   smart_links_clipboard  open whatever is on the clipboard
--
-- This file is the only one that talks to Rex. detect.lua finds candidates in
-- text and resolve.lua turns them into picker items.

local detect = require("smart_links.detect")
local resolve = require("smart_links.resolve")

local M = {}

local TERMINAL = "com.superlogical.terminal"
local SHELL = "com.superlogical.terminal.shell"

local function at(f)
  local where = f.path
  if f.lnum then where = where .. ":" .. f.lnum .. (f.col and (":" .. f.col) or "") end
  return where
end

-- `pane = true` editors run inside a new Rex pane; the others are apps.
M.editors = {
  vscode = { name = "VS Code", argv = function(f) return { "code", "--goto", at(f) } end },
  cursor = { name = "Cursor", argv = function(f) return { "cursor", "--goto", at(f) } end },
  zed    = { name = "Zed", argv = function(f) return { "zed", at(f) } end },
  nvim   = { name = "Neovim", pane = true,
             argv = function(f) return { "nvim", "+" .. (f.lnum or 1), f.path } end },
}

local config = {
  editor = "vscode",        -- a name from M.editors, or { name =, argv = function(file) }, optionally pane = true
  key = nil,                -- shortcut for the picker, such as "cmd+shift+o"
  copy_key = nil,           -- shortcut for the copy picker
  lines = 300,              -- how many lines from the bottom of the pane to scan
  split = "right",          -- where new panes open: "right" or "down"
  disable = {},             -- kinds to leave out: url, port, file, dir, issue, commit, container, pod
  rules = {},               -- extra patterns; see the README
}

local HOME = os.getenv("HOME") or ""

-- The Rex server may have been started by the app with a short PATH, so
-- commands are found by looking in the usual places as well.
local SEARCH = {}
for dir in (os.getenv("PATH") or ""):gmatch("[^:]+") do SEARCH[#SEARCH + 1] = dir end
for _, dir in ipairs({ "/opt/homebrew/bin", "/usr/local/bin", HOME .. "/.docker/bin", "/usr/bin", "/bin" }) do
  SEARCH[#SEARCH + 1] = dir
end

local found_commands = {}
local function find_command(name)
  if name:find("/", 1, true) then return name end
  if found_commands[name] == nil then
    found_commands[name] = false
    for _, dir in ipairs(SEARCH) do
      local f = io.open(dir .. "/" .. name)
      if f then
        f:close()
        found_commands[name] = dir .. "/" .. name
        break
      end
    end
  end
  return found_commands[name] or nil
end

local function exec(argv, opts)
  local program = find_command(argv[1])
  if not program then return nil end
  local full = { program }
  for i = 2, #argv do full[i] = argv[i] end
  return (rex.exec(full, opts))
end

local function kind_of(path)
  local dir = io.open(path .. "/.")
  if dir then dir:close() return "dir" end
  local file = io.open(path)
  if file then file:close() return "file" end
  return nil
end

local function editor()
  local e = type(config.editor) == "table" and config.editor or M.editors[config.editor]
  if not e then error("smart_links: unknown editor " .. tostring(config.editor), 0) end
  return e
end

local function url_to_path(pwd)
  local path = pwd:match("^file://[^/]*(/.*)$")
  if not path then return pwd end
  return (path:gsub("%%(%x%x)", function(hex) return string.char(tonumber(hex, 16)) end))
end

-- The directory the pane's program is working in.
local function pane_cwd(ctx)
  local reported = rex.block.call(TERMINAL, "pwd", { block_id = ctx.block_id })
  if reported and reported.pwd and reported.pwd ~= "" then return url_to_path(reported.pwd) end
  local proc = rex.block.call(TERMINAL, "process", { block_id = ctx.block_id })
  if proc then
    if proc.foreground and proc.foreground.cwd then return proc.foreground.cwd end
    for _, ancestor in ipairs(proc.ancestors or {}) do
      if ancestor.cwd then return ancestor.cwd end
    end
  end
  return HOME
end

local function last_lines(text, count)
  local lines = {}
  for line in (text .. "\n"):gmatch("(.-)\r?\n") do lines[#lines + 1] = line end
  local first = math.max(1, #lines - count + 1)
  return table.concat(lines, "\n", first, #lines)
end

local function pane_text(ctx)
  local screen, err = rex.block.call(TERMINAL, "format",
    { block_id = ctx.block_id, format = "text", trim = true, unwrap = true })
  if not screen then error("Smart Links can't read this pane: " .. tostring(err), 0) end
  return last_lines(screen.content or "", config.lines)
end

local function env_for(ctx, cwd)
  -- An action runs on this Mac even when the pane is on another machine, where
  -- this Mac's files, git and docker say nothing about what the pane printed.
  local remote = ctx.server ~= nil
  return {
    cwd = cwd, home = HOME, rules = config.rules, editor_name = editor().name, remote = remote,
    kind_of = remote and function() return nil end or kind_of,
    exec = remote and function() return nil end or exec,
    has = function(name) return not remote and find_command(name) ~= nil end,
  }
end

local function items_for(ctx, text)
  local cwd = pane_cwd(ctx)
  local env = env_for(ctx, cwd)
  local off = {}
  for _, kind in ipairs(config.disable) do off[kind] = true end
  if env.remote then off.port = true end
  local items = {}
  for _, item in ipairs(resolve.resolve(detect.scan(text, config.rules), env)) do
    if not off[item.kind] then items[#items + 1] = item end
  end
  return items
end

local function split(ctx, opts)
  local options = { cwd = opts.cwd }
  if opts.argv then options.command = opts.argv end
  if opts.keep_open then options.exit = { on_completion = false } end
  local _, err = rex.session.new_split{
    session_id = ctx.session_id,
    anchor_id = ctx.block_id,
    direction = config.split == "down" and "vertical" or "horizontal",
    side = "after",
    focus = true,
    layout = rex.layout.block{ flavor = SHELL, options = options, label = opts.label },
  }
  if err ~= nil then error("Smart Links couldn't open a pane: " .. tostring(err), 0) end
end

local function open_url(url)
  if not pcall(rex.client.queue, "client.url.open", { url = url }) then
    exec({ "open", url }, { timeout = 10 })
  end
end

local function perform(ctx, item, cwd)
  local a = item.action
  if a.type == "url" then
    open_url(a.url)
  elseif a.type == "file" then
    local e = editor()
    local argv = e.argv(a)
    if e.pane then
      split(ctx, { argv = argv, cwd = cwd, label = item.title })
    else
      local r = exec(argv, { timeout = 15 })
      if not r then error("Smart Links: `" .. argv[1] .. "` isn't installed or isn't on PATH", 0) end
      if not r.ok then error("Smart Links: " .. argv[1] .. " failed: " .. (r.stderr or ""), 0) end
    end
  elseif a.type == "dir" then
    split(ctx, { cwd = a.path, label = item.title })
  elseif a.type == "run" then
    split(ctx, { argv = a.argv, cwd = a.cwd or cwd, keep_open = a.keep_open, label = a.label })
  elseif a.type == "fn" then
    a.fn(a.match, a.captures, ctx)
  end
end

local function copy(text)
  local r = exec({ "pbcopy" }, { stdin = text, timeout = 5 })
  if not r or not r.ok then error("Smart Links couldn't write to the clipboard", 0) end
end

local function choose(ctx, items, title)
  local rows = {}
  for i, item in ipairs(items) do
    rows[i] = { id = tostring(i), title = item.title, subtitle = item.subtitle, icon = item.icon,
                detail = item.detail }
  end
  local id = rex.ui.pick{ title = title, placeholder = "Filter…", items = rows }
  return id and items[tonumber(id)] or nil
end

local function run_picker(ctx, mode)
  local items = items_for(ctx, pane_text(ctx))
  if #items == 0 then error("Smart Links: nothing to open in this pane", 0) end
  if mode == "copy" then
    for _, item in ipairs(items) do item.detail = "Copy" end
  end
  local item = choose(ctx, items, mode == "copy" and "Copy from pane" or "Open from pane")
  if not item then return end
  if mode == "copy" then copy(item.copy) else perform(ctx, item, pane_cwd(ctx)) end
end

local function run_clipboard(ctx)
  local pasted = exec({ "pbpaste" }, { timeout = 5 })
  local text = pasted and pasted.stdout or ""
  if text:match("^%s*$") then error("Smart Links: the clipboard is empty", 0) end
  local items = items_for(ctx, text)
  if #items == 0 then error("Smart Links: nothing on the clipboard to open", 0) end
  local item = #items == 1 and items[1] or choose(ctx, items, "Open from clipboard")
  if item then perform(ctx, item, pane_cwd(ctx)) end
end

--- Call once from ~/.config/rex/init.lua.
function M.setup(opts)
  for key, value in pairs(opts or {}) do
    if config[key] == nil and key ~= "key" and key ~= "copy_key" then
      error("smart_links: unknown option " .. tostring(key), 0)
    end
    config[key] = value
  end
  editor()
  for index, rule in ipairs(config.rules) do
    if type(rule.pattern) ~= "string" or not (rule.url or rule.run) then
      error("smart_links: rule " .. index .. " needs a pattern and a url or run", 0)
    end
  end

  rex.action{
    name = "smart_links",
    title = "Smart Links: Open from Pane…",
    description = "Lists the files, links, issues, commits, containers and pods printed in the focused pane, and opens the one you pick.",
    category = "Smart Links",
    keywords = "url link file path open goto hint issue pr commit docker kubectl pod logs",
    run = function(ctx) run_picker(ctx, "open") end,
  }
  rex.action{
    name = "smart_links_copy",
    title = "Smart Links: Copy from Pane…",
    description = "Lists the same things and copies the one you pick: full paths, full commit hashes, and URLs.",
    category = "Smart Links",
    keywords = "url link file path copy yank clipboard hash",
    run = function(ctx) run_picker(ctx, "copy") end,
  }
  rex.action{
    name = "smart_links_clipboard",
    title = "Smart Links: Open Clipboard",
    description = "Opens what you last copied, such as a file reference selected with the mouse.",
    category = "Smart Links",
    keywords = "url link file path open clipboard selection paste",
    run = run_clipboard,
  }

  if config.key then rex.bind(config.key, "smart_links") end
  if config.copy_key then rex.bind(config.copy_key, "smart_links_copy") end
end

-- Exposed for tests.
M._items = function(ctx) return items_for(ctx, pane_text(ctx)) end
M._perform = perform
M._url_to_path = url_to_path
M._last_lines = last_lines

return M
