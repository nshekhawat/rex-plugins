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
-- text, resolve.lua turns them into picker items, and config.lua holds the
-- options. docs/smart-links.md describes every option.

local detect = require("smart_links.detect")
local resolve = require("smart_links.resolve")
local options = require("smart_links.config")

local M = {}

local TERMINAL = "com.superlogical.terminal"
local SHELL = "com.superlogical.terminal.shell"

local config = options.build()

local function at(f)
  local where = f.path
  if f.lnum then where = where .. ":" .. f.lnum .. (f.col and (":" .. f.col) or "") end
  return where
end

local function goto_flag(command)
  return function(f) return { command, "--goto", at(f) } end
end

local function in_pane(command)
  return function(f) return { command, "+" .. (f.lnum or 1), f.path } end
end

-- `pane = true` editors run inside a new Rex pane; the others are apps.
-- `command` is what "auto" looks for to tell whether the editor is installed.
M.editors = {
  vscode   = { name = "VS Code", command = "code", argv = goto_flag("code") },
  insiders = { name = "VS Code Insiders", command = "code-insiders", argv = goto_flag("code-insiders") },
  cursor   = { name = "Cursor", command = "cursor", argv = goto_flag("cursor") },
  windsurf = { name = "Windsurf", command = "windsurf", argv = goto_flag("windsurf") },
  zed      = { name = "Zed", command = "zed", argv = function(f) return { "zed", at(f) } end },
  sublime  = { name = "Sublime Text", command = "subl", argv = function(f) return { "subl", at(f) } end },
  nvim     = { name = "Neovim", command = "nvim", pane = true, argv = in_pane("nvim") },
  vim      = { name = "Vim", command = "vim", pane = true, argv = in_pane("vim") },
  helix    = { name = "Helix", command = "hx", pane = true, argv = function(f) return { "hx", at(f) } end },
  system   = { name = "default app", command = "open", argv = function(f) return { "open", f.path } end },
}

-- The order "auto" tries editors in.
local AUTO = { "vscode", "cursor", "zed", "windsurf", "sublime", "insiders", "nvim", "helix", "vim", "system" }

local HOME = os.getenv("HOME") or ""

-- The Rex server may have been started by the app with a short PATH, so
-- commands are found by looking in the usual places as well.
local SEARCH = {}
for dir in (os.getenv("PATH") or ""):gmatch("[^:]+") do SEARCH[#SEARCH + 1] = dir end
for _, dir in ipairs({ "/opt/homebrew/bin", "/usr/local/bin", HOME .. "/.local/bin", HOME .. "/.docker/bin",
                       "/usr/bin", "/bin" }) do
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

local function named_editor(name)
  if type(name) == "table" then return name end
  local e = config.editors[name] or M.editors[name]
  if not e then error("Smart Links: no editor called \"" .. tostring(name) .. "\"", 0) end
  return e
end

local auto_editor
local function editor_for(path)
  local ext = path and path:match("%.([%w_]+)$")
  local by_ext = ext and (config.open_with[ext] or config.open_with[ext:lower()])
  if by_ext then return named_editor(by_ext) end
  if config.editor ~= "auto" then return named_editor(config.editor) end
  if not auto_editor then
    for _, name in ipairs(AUTO) do
      if find_command(M.editors[name].command) then
        auto_editor = M.editors[name]
        break
      end
    end
  end
  return auto_editor or M.editors.system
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
    cwd = cwd, home = HOME, rules = config.rules, commands = config.commands, remote = remote,
    editor_name = function(path) return editor_for(path).name end,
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
  env.off = off
  local items = {}
  for _, item in ipairs(resolve.resolve(detect.scan(text, config.rules), env)) do
    if not off[item.kind] then
      if config.newest_first then items[#items + 1] = item else table.insert(items, 1, item) end
    end
  end
  return items, cwd, env
end

--- Opens a new pane beside the one the action ran in.
-- opts: argv (a command; a shell without it), cwd, label, keep_open.
function M.open_pane(ctx, opts)
  local pane_options = { cwd = opts.cwd }
  if opts.argv then pane_options.command = opts.argv end
  if opts.keep_open then pane_options.exit = { on_completion = false } end
  local before = config.split == "left" or config.split == "up"
  local _, err = rex.session.new_split{
    session_id = ctx.session_id,
    anchor_id = ctx.block_id,
    direction = (config.split == "down" or config.split == "up") and "vertical" or "horizontal",
    side = before and "before" or "after",
    -- Rex's ratio is the share of the first part; config.ratio is the new pane's.
    ratio = before and config.ratio or (1 - config.ratio),
    focus = true,
    layout = rex.layout.block{ flavor = SHELL, options = pane_options, label = opts.label },
  }
  if err ~= nil then error("Smart Links couldn't open a pane: " .. tostring(err), 0) end
end

--- Opens a URL in the configured browser.
function M.open_url(url)
  if config.browser then
    local r = exec({ "open", "-a", config.browser, url }, { timeout = 10 })
    if not r or not r.ok then error("Smart Links couldn't open " .. config.browser .. ": " .. (r and r.stderr or ""), 0) end
  elseif not pcall(rex.client.queue, "client.url.open", { url = url }) then
    exec({ "open", url }, { timeout = 10 })
  end
end

--- Opens a file in the configured editor. file: path, and optionally lnum and col.
function M.open_file(ctx, file, cwd)
  local e = editor_for(file.path)
  local argv = e.argv(file)
  if e.pane then
    M.open_pane(ctx, { argv = argv, cwd = cwd, label = file.path:match("[^/]+$") })
    return
  end
  local r = exec(argv, { timeout = 15 })
  if not r then error("Smart Links: `" .. argv[1] .. "` isn't installed or isn't on PATH", 0) end
  if not r.ok then error("Smart Links: " .. argv[1] .. " failed: " .. (r.stderr or ""), 0) end
end

local function default_action(ctx, item, cwd)
  local a = item.action
  if a.type == "url" then
    M.open_url(a.url)
  elseif a.type == "file" then
    M.open_file(ctx, a, cwd)
  elseif a.type == "dir" then
    M.open_pane(ctx, { cwd = a.path, label = item.title })
  elseif a.type == "run" then
    M.open_pane(ctx, { argv = a.argv, cwd = a.cwd or cwd, keep_open = a.keep_open, label = a.label })
  elseif a.type == "fn" then
    a.fn(a.match, a.captures, ctx)
  end
end

local function perform(ctx, item, cwd)
  local handler = config.handlers[item.kind]
  if not handler then return default_action(ctx, item, cwd) end
  -- A handler can still fall back to the built-in behavior by calling default().
  handler(item, ctx, function() default_action(ctx, item, cwd) end)
end

local function copy(text)
  local r = exec({ "pbcopy" }, { stdin = text, timeout = 5 })
  if not r or not r.ok then error("Smart Links couldn't write to the clipboard", 0) end
end

local function choose(items, title)
  local rows = {}
  for i, item in ipairs(items) do
    rows[i] = { id = tostring(i), title = item.title, subtitle = item.subtitle, icon = item.icon,
                detail = item.detail }
  end
  local id = rex.ui.pick{ title = title, placeholder = "Filter…", items = rows }
  return id and items[tonumber(id)] or nil
end

-- An empty list is normal in a new pane, so it gets a row that says so
-- instead of failing the action.
local function nothing(title)
  rex.ui.pick{ title = title, items = { { id = "none", title = "Nothing to open here yet",
    subtitle = "Smart Links lists files, links, issues, commits, containers and pods once the pane prints some.",
    icon = "link" } } }
end

local function run_picker(ctx, mode)
  local items, cwd, env = items_for(ctx, pane_text(ctx))
  if config.context then
    -- Always last: these are about the pane, not about what it printed.
    for _, item in ipairs(resolve.context(env)) do
      if not env.off[item.kind] then items[#items + 1] = item end
    end
  end
  local title = mode == "copy" and "Copy from pane" or "Open from pane"
  if #items == 0 then return nothing(title) end
  if mode == "copy" then
    for _, item in ipairs(items) do item.detail = "Copy" end
  end
  local item = choose(items, title)
  if not item then return end
  if mode == "copy" then copy(item.copy) else perform(ctx, item, cwd) end
end

local function run_clipboard(ctx)
  local pasted = exec({ "pbpaste" }, { timeout = 5 })
  local text = pasted and pasted.stdout or ""
  local items, cwd = items_for(ctx, text)
  if #items == 0 then return nothing("Open from clipboard") end
  local item = #items == 1 and items[1] or choose(items, "Open from clipboard")
  if item then perform(ctx, item, cwd) end
end

--- Call once from ~/.config/rex/init.lua. Every option is optional.
function M.setup(opts)
  config = options.build(opts)
  auto_editor = nil
  if config.editor ~= "auto" then named_editor(config.editor) end
  for _, name in pairs(config.open_with) do named_editor(name) end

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

  if config.keys.open then rex.bind(config.keys.open, "smart_links") end
  if config.keys.copy then rex.bind(config.keys.copy, "smart_links_copy") end
  if config.keys.clipboard then rex.bind(config.keys.clipboard, "smart_links_clipboard") end
end

-- Exposed for tests.
M._items = function(ctx)
  local items, _, env = items_for(ctx, pane_text(ctx))
  for _, item in ipairs(config.context and resolve.context(env) or {}) do
    if not env.off[item.kind] then items[#items + 1] = item end
  end
  return items
end
M._perform = perform
M._editor_for = editor_for

return M
