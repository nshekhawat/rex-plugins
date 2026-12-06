-- Finds things worth acting on in a screenful of terminal text.
--
-- Pure Lua 5.1 with no Rex dependency, so it runs under any Lua for tests.
-- It only reads text: nothing here touches the filesystem or runs commands.
-- Candidates that need checking against the real world (does this file exist,
-- is this hex string a commit) are confirmed later by resolve.lua.

local M = {}

-- Characters allowed in a path token. Paths with spaces are not detected.
local P = "[%w%._%-%+/~@]"

local LOCAL_HOSTS = { ["localhost"] = true, ["127.0.0.1"] = true, ["0.0.0.0"] = true }

local function has_letter(s) return s:find("%a") ~= nil end

-- A URL at the end of a sentence or inside brackets drags punctuation along.
local function trim_url(u)
  local closers = { [")"] = "(", ["]"] = "[", ["}"] = "{" }
  while #u > 0 do
    local last = u:sub(-1)
    if last:find("[%.,;:!%?'\"]") then
      u = u:sub(1, -2)
    elseif closers[last] then
      local _, opens = u:gsub("%" .. closers[last], "")
      local _, closes = u:gsub("%" .. last, "")
      if closes > opens then u = u:sub(1, -2) else break end
    else
      break
    end
  end
  return u
end

local function trim_path(p)
  return (p:gsub("[%.,:]+$", ""))
end

-- Walks every match of `pattern` in the working copy of a line. `fn` gets the
-- captures and returns a candidate plus, optionally, how many trailing
-- characters of the match it did not use. Used text is blanked out so a later,
-- looser pattern can't match it again.
local function take(state, pattern, fn)
  local init = 1
  while true do
    local found = { state.work:find(pattern, init) }
    local s, e = found[1], found[2]
    if not s then return end
    local caps = {}
    for i = 3, #found do caps[#caps + 1] = found[i] end
    state.match = state.work:sub(s, e)
    local cand, unused = fn(unpack(caps))
    if cand then
      e = e - (unused or 0)
      cand.line = state.line
      cand.row = state.row
      cand.pos = s
      state.out[#state.out + 1] = cand
      state.work = state.work:sub(1, s - 1) .. string.rep(" ", e - s + 1) .. state.work:sub(e + 1)
    end
    init = e + 1
    if init > #state.work then return end
  end
end

local function file_ref(path, line, col)
  path = trim_path(path)
  if path == "" or not has_letter(path) then return nil end
  return { kind = "file", text = path .. ":" .. line .. (col and (":" .. col) or ""),
           path = path, lnum = tonumber(line), col = col and tonumber(col) or nil }
end

local function scan_line(state, rules)
  take(state, "(https?://[^%s<>\"'`]+)", function(raw)
    local url = trim_url(raw)
    if #url <= #"https://" then return nil end
    return { kind = "url", text = url, url = url }, #raw - #url
  end)

  -- User rules come next so they can claim text before the other built-ins do.
  for index, rule in ipairs(rules) do
    take(state, rule.pattern, function(...)
      local caps = { ... }
      return { kind = "custom", rule = index, captures = caps, match = state.match, text = state.match }
    end)
  end

  take(state, 'File "([^"]+)", line (%d+)', function(path, line)
    return { kind = "file", text = path .. ":" .. line, path = path, lnum = tonumber(line) }
  end)

  take(state, "([%w%-_%.]+/[%w%-_%.]+)#(%d+)", function(repo, num)
    return { kind = "repo_issue", text = repo .. "#" .. num, repo = repo, number = num }
  end)

  take(state, "([%w%.%-]+):(%d+)", function(host, port)
    local n = tonumber(port)
    local is_ip = host:match("^%d+%.%d+%.%d+%.%d+$") ~= nil
    if not (LOCAL_HOSTS[host] or is_ip) or n < 1 or n > 65535 then return nil end
    local target = (host == "0.0.0.0") and "localhost" or host
    return { kind = "port", text = host .. ":" .. port, url = "http://" .. target .. ":" .. port }
  end)

  take(state, "(" .. P .. "+)%((%d+),(%d+)%)", file_ref)
  take(state, "(" .. P .. "+):(%d+):(%d+)", file_ref)
  take(state, "(" .. P .. "+):(%d+)", file_ref)

  take(state, "(" .. P .. "+)", function(token)
    local path = trim_path(token)
    if not path:find("/", 1, true) or not has_letter(path) or path:sub(1, 2) == "//" then return nil end
    return { kind = "path", text = path, path = path }, #token - #path
  end)

  take(state, "()#(%d+)()", function(s, num, e)
    local before, after = state.work:sub(s - 1, s - 1), state.work:sub(e, e)
    if #num > 6 or before:find("[%w&#]") or after:find("[%w_]") then return nil end
    return { kind = "issue", text = "#" .. num, number = num }
  end)

  take(state, "([%w_]+)", function(word)
    if #word < 7 or #word > 64 or not word:match("^[0-9a-f]+$") then return nil end
    if not (word:find("%d") and word:find("%a")) then return nil end
    return { kind = "hex", text = word, hex = word }
  end)
end

-- `kubectl get pods` and `docker ps` print tables whose header says what the
-- rows are, so their names can be trusted without asking either tool.
local function table_header(line)
  if line:match("^NAMESPACE%s+NAME%s+READY%s+STATUS") then return "pods_ns" end
  if line:match("^NAME%s+READY%s+STATUS") then return "pods" end
  if line:match("^CONTAINER ID%s+IMAGE") then return "docker" end
  return nil
end

local function table_row(mode, line)
  if mode == "pods" then
    local name, _, status = line:match("^(%S+)%s+(%d+/%d+)%s+(%S+)")
    if name then return { kind = "pod", text = name, pod = name, detail = status } end
  elseif mode == "pods_ns" then
    local ns, name, _, status = line:match("^(%S+)%s+(%S+)%s+(%d+/%d+)%s+(%S+)")
    if ns then return { kind = "pod", text = name, pod = name, namespace = ns, detail = status } end
  elseif mode == "docker" then
    local id, image = line:match("^(%x%x%x%x%x%x%x%x%x%x%x%x)%s+(%S+)")
    local name = line:match("(%S+)%s*$")
    if id then return { kind = "container", text = name or id, container = id, detail = image } end
  end
  return nil
end

local function key_of(c)
  if c.kind == "file" then return "file:" .. c.path .. ":" .. (c.lnum or "") end
  if c.kind == "container" then return "container:" .. c.container end
  if c.kind == "pod" then return "pod:" .. (c.namespace or "") .. "/" .. c.pod end
  if c.kind == "custom" then return "custom:" .. c.rule .. ":" .. c.text end
  return c.kind .. ":" .. c.text
end

--- Returns candidates found in `text`, newest (lowest on screen) first.
-- `rules` is an optional list of { pattern = <Lua pattern>, ... } user rules.
function M.scan(text, rules)
  rules = rules or {}
  local found, mode, row = {}, nil, 0
  for line in (text .. "\n"):gmatch("(.-)\r?\n") do
    row = row + 1
    local header = table_header(line)
    if header then
      mode = header
    else
      local entry = mode and table_row(mode, line)
      if entry then
        entry.line, entry.row, entry.pos = line, row, 1
        found[#found + 1] = entry
        if entry.kind == "container" then
          -- The id and name are now covered; scan the rest (ports, image) as text.
          line = line:gsub(entry.container, string.rep(" ", #entry.container), 1)
        end
      else
        mode = nil
      end
      if not entry or entry.kind == "container" then
        local state = { work = line, line = line, row = row, out = found }
        if entry then state.work = state.work:gsub("%S+%s*$", "") end
        scan_line(state, rules)
      end
    end
  end

  -- Keep the lowest occurrence of each thing, then list bottom-up.
  local last, order = {}, {}
  for _, c in ipairs(found) do last[key_of(c)] = c end
  for _, c in pairs(last) do order[#order + 1] = c end
  table.sort(order, function(a, b)
    if a.row ~= b.row then return a.row > b.row end
    return (a.pos or 0) < (b.pos or 0)
  end)
  return order
end

M.trim_url = trim_url

return M
