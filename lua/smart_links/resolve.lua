-- Turns detect.lua's candidates into picker items with an action each.
--
-- Everything that touches the outside world goes through `env`, so tests can
-- pass a fake one:
--   env.cwd, env.home        directories of the pane being scanned
--   env.kind_of(path)        "file", "dir", or nil when the path doesn't exist
--   env.exec(argv, opts)     runs a command; returns { ok, stdout } or nil
--   env.has(name)            whether a command is installed
--   env.editor_name(path)    shown in the picker, such as "VS Code"
--   env.commands             pane commands for commit, container and pod
--   env.rules                the user's custom rules

local config = require("smart_links.config")

local M = {}

local function squeeze(line)
  line = (line or ""):gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " ")
  if #line > 110 then line = line:sub(1, 107) .. "..." end
  return line
end

local function lines_of(text)
  local out = {}
  for line in ((text or "") .. "\n"):gmatch("(.-)\r?\n") do
    if line ~= "" then out[#out + 1] = line end
  end
  return out
end

--- Splits a git remote URL into its host and "owner/repo".
function M.parse_remote(url)
  url = (url or ""):gsub("%s+$", "")
  local host, path = url:match("^[%w%._%-]+@([^:/]+):(.+)$")
  if not host then
    host, path = url:match("^%a[%w%+]*://([^/]+)/(.+)$")
    if host then host = host:gsub("^.*@", ""):gsub(":%d+$", "") end
  end
  if not host then return nil end
  path = path:gsub("/+$", ""):gsub("%.git$", "")
  if not path:find("/", 1, true) then return nil end
  return host, path
end

function M.issue_url(host, repo, number)
  local sep = host:find("gitlab", 1, true) and "/-/issues/" or "/issues/"
  return "https://" .. host .. "/" .. repo .. sep .. number
end

-- Git facts about the pane's directory, looked up at most once per scan.
local function git(env)
  if env._git == nil then
    local info = false
    local top = env.exec({ "git", "-C", env.cwd, "rev-parse", "--show-toplevel" }, { timeout = 3 })
    if top and top.ok then
      info = { root = (top.stdout:gsub("%s+$", "")) }
      local remote = env.exec({ "git", "-C", env.cwd, "remote", "get-url", "origin" }, { timeout = 3 })
      if remote and remote.ok then info.host, info.repo = M.parse_remote(remote.stdout) end
    end
    env._git = info
  end
  return env._git or nil
end

-- Finds the file a printed path refers to. Compilers print paths relative to
-- where they ran, which is usually the pane's directory or the repo root, and
-- `git diff` prefixes them with a/ and b/.
local function locate(env, path)
  local tries = {}
  if path == "~" or path:sub(1, 2) == "~/" then
    tries[1] = env.home .. path:sub(2)
  elseif path:sub(1, 1) == "/" then
    tries[1] = path
  else
    local rel = path:gsub("^%./", "")
    local bases = { env.cwd }
    local info = git(env)
    if info and info.root ~= env.cwd then bases[2] = info.root end
    for _, base in ipairs(bases) do tries[#tries + 1] = base .. "/" .. rel end
    local stripped = rel:match("^[ab]/(.+)$")
    if stripped then
      for _, base in ipairs(bases) do tries[#tries + 1] = base .. "/" .. stripped end
    end
  end
  for _, candidate in ipairs(tries) do
    local kind = env.kind_of(candidate)
    if kind then return candidate, kind end
  end
  return nil
end

local function expand(template, captures, whole)
  return (template:gsub("%%(%d)", function(d)
    if d == "0" then return whole end
    local value = captures[tonumber(d)]
    return type(value) == "string" and value or ""
  end))
end

-- Which hex strings are commits here, and what each commit's subject is.
local function commits(env, hexes)
  local info = git(env)
  if not info or #hexes == 0 then return {} end
  local check = env.exec({ "git", "-C", env.cwd, "cat-file", "--batch-check" },
    { stdin = table.concat(hexes, "\n") .. "\n", timeout = 5 })
  if not check or not check.ok then return {} end
  local answers, full, found = lines_of(check.stdout), {}, {}
  for i, hex in ipairs(hexes) do
    local sha, kind = (answers[i] or ""):match("^(%x+) (%a+) ")
    if kind == "commit" then
      found[hex] = { sha = sha, subject = "" }
      full[#full + 1] = sha
    end
  end
  if #full > 0 then
    local argv = { "git", "-C", env.cwd, "show", "-s", "--format=%H%x09%s" }
    for _, sha in ipairs(full) do argv[#argv + 1] = sha end
    local shown = env.exec(argv, { timeout = 5 })
    local subjects = {}
    for _, line in ipairs(lines_of(shown and shown.stdout)) do
      local sha, subject = line:match("^(%x+)\t(.*)$")
      if sha then subjects[sha] = subject end
    end
    for _, commit in pairs(found) do commit.subject = subjects[commit.sha] or "" end
  end
  return found
end

-- Containers whose id starts with one of the hex strings on screen.
local function containers(env, hexes)
  if #hexes == 0 or not env.has("docker") then return {} end
  local ps = env.exec({ "docker", "ps", "-a", "--no-trunc", "--format", "{{.ID}}\t{{.Names}}\t{{.Image}}" },
    { timeout = 2 })
  if not ps or not ps.ok then return {} end
  local found = {}
  for _, line in ipairs(lines_of(ps.stdout)) do
    local id, name, image = line:match("^(%x+)\t([^\t]*)\t(.*)$")
    for _, hex in ipairs(hexes) do
      if id and id:sub(1, #hex) == hex then found[hex] = { name = name, image = image } end
    end
  end
  return found
end

--- Items that are about the pane itself, not about anything it printed: its
-- folder and its repository. They keep the picker useful in an empty pane.
function M.context(env)
  local items = {}
  if env.remote or not env.kind_of(env.cwd) then return items end
  local shown = env.cwd
  if env.home ~= "" and shown:sub(1, #env.home) == env.home then shown = "~" .. shown:sub(#env.home + 1) end
  items[#items + 1] = { kind = "folder", title = "This folder", subtitle = shown, icon = "folder",
                        detail = "Open in " .. env.editor_name(nil), copy = env.cwd, data = { path = env.cwd, text = shown },
                        action = { type = "file", path = env.cwd } }
  local info = git(env)
  if info and info.host and info.repo then
    local url = "https://" .. info.host .. "/" .. info.repo
    items[#items + 1] = { kind = "repo", title = "This repository", subtitle = info.repo .. " on " .. info.host,
                          icon = "branch", detail = "Open in browser", copy = url,
                          data = { url = url, host = info.host, repo = info.repo, text = info.repo },
                          action = { type = "url", url = url } }
  end
  return items
end

--- Returns picker items for `candidates`, in the same order.
function M.resolve(candidates, env)
  local hexes, docker_hexes = {}, {}
  for _, c in ipairs(candidates) do
    if c.kind == "hex" then hexes[#hexes + 1] = c.hex end
  end
  local commit_of = commits(env, hexes)
  for _, hex in ipairs(hexes) do
    if not commit_of[hex] and (#hex == 12 or #hex == 64) then docker_hexes[#docker_hexes + 1] = hex end
  end
  local container_of = containers(env, docker_hexes)

  local items, seen = {}, {}
  local function add(item, c)
    local key = item.kind .. "\0" .. item.title
    if seen[key] then return end
    seen[key] = true
    item.subtitle = item.subtitle or squeeze(c.line)
    item.copy = item.copy or c.text
    item.data = item.data or {}
    item.data.text = c.text
    items[#items + 1] = item
  end

  for _, c in ipairs(candidates) do
    if c.kind == "url" or c.kind == "port" then
      add({ kind = c.kind, title = c.text, icon = c.kind == "url" and "globe" or "server",
            detail = "Open in browser", data = { url = c.url }, action = { type = "url", url = c.url } }, c)

    elseif c.kind == "file" or c.kind == "path" then
      local path, kind = locate(env, c.path)
      if kind == "file" then
        add({ kind = "file", title = c.text, icon = "document", detail = "Open in " .. env.editor_name(path),
              copy = path, data = { path = path, lnum = c.lnum, col = c.col }, action = { type = "file", path = path, lnum = c.lnum, col = c.col } }, c)
      elseif kind == "dir" and not c.lnum and path ~= env.cwd then  -- the prompt prints the pane's own directory
        add({ kind = "dir", title = c.text, icon = "folder", detail = "Open in new pane",
              copy = path, data = { path = path }, action = { type = "dir", path = path } }, c)
      end

    elseif c.kind == "issue" or c.kind == "repo_issue" then
      local info = git(env)
      local host = info and info.host or (c.repo and "github.com")
      local repo = c.repo or (info and info.repo)
      if host and repo then
        local url = M.issue_url(host, repo, c.number)
        add({ kind = "issue", title = c.text, icon = "tag", subtitle = repo .. " on " .. host,
              detail = "Open issue or PR", copy = url,
              data = { url = url, host = host, repo = repo, number = c.number }, action = { type = "url", url = url } }, c)
      end

    elseif c.kind == "hex" then
      local commit, container = commit_of[c.hex], container_of[c.hex]
      if commit then
        add({ kind = "commit", title = c.hex, icon = "branch", subtitle = commit.subject, detail = "Show commit",
              copy = commit.sha, data = { sha = commit.sha, subject = commit.subject },
              action = { type = "run", label = "git show " .. commit.sha:sub(1, 8), cwd = env.cwd,
                         argv = config.fill(env.commands.commit, { sha = commit.sha }) } }, c)
      elseif container then
        add({ kind = "container", title = container.name ~= "" and container.name or c.hex, icon = "package",
              subtitle = container.image, detail = "Follow logs", copy = c.hex,
              data = { id = c.hex, name = container.name, image = container.image },
              action = { type = "run", label = "logs " .. container.name, keep_open = true,
                         argv = config.fill(env.commands.container, { id = c.hex, name = container.name }) } }, c)
      end

    elseif c.kind == "container" then
      add({ kind = "container", title = c.text, icon = "package", subtitle = c.detail, detail = "Follow logs",
            copy = c.container, data = { id = c.container, name = c.text, image = c.detail },
            action = { type = "run", label = "logs " .. c.text, keep_open = true,
                       argv = config.fill(env.commands.container, { id = c.container, name = c.text }) } }, c)

    elseif c.kind == "pod" then
      local argv = config.fill(env.commands.pod, { pod = c.pod, namespace = c.namespace })
      add({ kind = "pod", title = c.text, icon = "server", detail = "Follow logs",
            subtitle = (c.namespace and (c.namespace .. " · ") or "") .. (c.detail or ""),
            data = { pod = c.pod, namespace = c.namespace, status = c.detail },
            action = { type = "run", label = "logs " .. c.pod, keep_open = true, argv = argv } }, c)

    elseif c.kind == "custom" then
      local rule = env.rules[c.rule]
      local item = { kind = "custom", title = c.text, icon = rule.icon or "link",
                     detail = rule.title or "Open", data = { match = c.match, captures = c.captures } }
      if rule.url then
        item.action = { type = "url", url = expand(rule.url, c.captures, c.match) }
        item.copy = item.action.url
      elseif rule.run then
        item.action = { type = "fn", fn = rule.run, match = c.match, captures = c.captures }
      end
      if item.action then add(item, c) end
    end
  end
  return items
end

return M
