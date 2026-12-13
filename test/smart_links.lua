-- Unit tests for detect.lua and resolve.lua. Run with `make test`
-- (any Lua 5.1, such as luajit). These need no Rex server.

package.path = "lua/?.lua;lua/?/init.lua;" .. package.path

local detect = require("smart_links.detect")
local resolve = require("smart_links.resolve")
local config = require("smart_links.config")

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

-- kind and text of each candidate, in the order scan returns them
local function kinds(text, rules)
  local out = {}
  for _, c in ipairs(detect.scan(text, rules)) do out[#out + 1] = c.kind .. " " .. c.text end
  return out
end

local function first(text, kind)
  for _, c in ipairs(detect.scan(text)) do
    if c.kind == kind then return c end
  end
end

---------------------------------------------------------------------------
-- detect
---------------------------------------------------------------------------

check("url plain", kinds("see https://example.com/a/b?x=1#frag now"), { "url https://example.com/a/b?x=1#frag" })
check("url trailing punctuation", kinds("Docs: https://example.com/docs."), { "url https://example.com/docs" })
check("url in parentheses", kinds("(see https://example.com/a)"), { "url https://example.com/a" })
check("url with balanced parens", kinds("https://en.wikipedia.org/wiki/Lua_(language)"),
  { "url https://en.wikipedia.org/wiki/Lua_(language)" })
check("url port is not a port item", kinds("http://localhost:3000/health"), { "url http://localhost:3000/health" })

check("go compiler error", kinds("./internal/server/http.go:42:7: undefined: foo"),
  { "file ./internal/server/http.go:42:7" })
local go = first("./internal/server/http.go:42:7: undefined: foo", "file")
check("go error fields", { go.path, go.lnum, go.col }, { "./internal/server/http.go", 42, 7 })
check("bare file with line", kinds("main.go:12: unused variable"), { "file main.go:12" })
check("python traceback", kinds('  File "/app/src/run.py", line 88, in main'), { "file /app/src/run.py:88" })
check("typescript error", kinds("src/app.ts(12,5): error TS2304"), { "file src/app.ts:12:5" })
check("node stack frame", kinds("    at Object.<anonymous> (/srv/app/index.js:10:15)"),
  { "file /srv/app/index.js:10:15" })
check("rust arrow", kinds("  --> src/main.rs:5:9"), { "file src/main.rs:5:9" })
check("bare path", kinds("modified:   lua/smart_links/init.lua"), { "path lua/smart_links/init.lua" })
check("home path", kinds("config at ~/.config/rex/init.lua."), { "path ~/.config/rex/init.lua" })
check("clock time is not a file", kinds("started at 12:30:45 today"), {})
check("fraction is not a path", kinds("passed 3/4 checks"), {})

check("localhost port", kinds("listening on localhost:8080"), { "port localhost:8080" })
check("wildcard address", first("Serving on 0.0.0.0:8000", "port").url, "http://localhost:8000")
check("ip and port", first("upstream 192.168.1.20:8888 ready", "port").url, "http://192.168.1.20:8888")
check("out of range port is not a port", first("localhost:99999", "port"), nil)

check("issue ref", kinds("Fixes #123 and closes #7."), { "issue #123", "issue #7" })
check("repo issue ref", kinds("see golang/go#4321"), { "repo_issue golang/go#4321" })
check("hex colour is not an issue", kinds("color: #1a2b3c;"), {})
check("html entity is not an issue", kinds("&#123;"), {})
check("long number is not an issue", kinds("order #12345678"), {})

check("short sha", kinds("commit 3f2a9c1 Fix the thing"), { "hex 3f2a9c1" })
check("full sha", kinds("3f2a9c1b8e7d6a5f4c3b2a1908f7e6d5c4b3a291"),
  { "hex 3f2a9c1b8e7d6a5f4c3b2a1908f7e6d5c4b3a291" })
check("digits only is not a sha", kinds("pid 12345678"), {})
check("word is not a sha", kinds("the defaced facade"), {})
check("uppercase hex is not a sha", kinds("ABCDEF1234"), {})

check("pods table", kinds("NAME                     READY   STATUS    RESTARTS   AGE\n" ..
                          "api-7d9f8b6c5-x2x4q      1/1     Running   0          3d\n" ..
                          "worker-0                 0/1     Pending   2          5m\n" ..
                          "$ "),
  { "pod worker-0", "pod api-7d9f8b6c5-x2x4q" })
local pod = first("NAMESPACE     NAME          READY   STATUS    RESTARTS   AGE\n" ..
                  "kube-system   coredns-abc   1/1     Running   0          9d", "pod")
check("pods table with namespace", { pod.pod, pod.namespace, pod.detail }, { "coredns-abc", "kube-system", "Running" })
check("deployments table is not pods", kinds("NAME   READY   UP-TO-DATE   AVAILABLE   AGE\napi    2/2     2            2           3d"), {})

local ps = "CONTAINER ID   IMAGE          COMMAND   CREATED   STATUS   PORTS                    NAMES\n" ..
           "4f1c2d3e5a6b   redis:7        \"redis\"   2h ago    Up 2h    0.0.0.0:6379->6379/tcp   cache"
check("docker ps table", { first(ps, "container").text, first(ps, "port").text }, { "cache", "0.0.0.0:6379" })
check("docker ps id", first(ps, "container").container, "4f1c2d3e5a6b")

check("dedupe keeps one", #detect.scan("a.go:1: x\na.go:1: x\na.go:1: x"), 1)
check("newest first", kinds("https://old.example\nhttps://new.example"),
  { "url https://new.example", "url https://old.example" })
check("left to right within a line", kinds("https://a.example then https://b.example"),
  { "url https://a.example", "url https://b.example" })

local jira = { { pattern = "%u%u+%-%d+", url = "https://jira.example/browse/%0" } }
check("custom rule", kinds("working on PROJ-123 today", jira), { "custom PROJ-123" })
check("custom rule leaves URLs whole", kinds("see https://x.example/PROJ-9", jira), { "url https://x.example/PROJ-9" })
check("without the rule it is a hash", kinds("build-abc1234"), { "hex abc1234" })
check("custom rule wins over other built-ins",
  kinds("build-abc1234", { { pattern = "build%-%x+", url = "https://ci.example/%0" } }), { "custom build-abc1234" })

---------------------------------------------------------------------------
-- resolve
---------------------------------------------------------------------------

check("remote ssh", { resolve.parse_remote("git@github.com:acme/widgets.git\n") }, { "github.com", "acme/widgets" })
check("remote https", { resolve.parse_remote("https://github.com/acme/widgets") }, { "github.com", "acme/widgets" })
check("remote ssh url", { resolve.parse_remote("ssh://git@gitlab.example.com:2222/team/sub/app.git") },
  { "gitlab.example.com", "team/sub/app" })
check("remote local path", { resolve.parse_remote("/srv/git/app.git") }, {})
check("github issue url", resolve.issue_url("github.com", "acme/widgets", "12"),
  "https://github.com/acme/widgets/issues/12")
check("gitlab issue url", resolve.issue_url("gitlab.com", "acme/widgets", "12"),
  "https://gitlab.com/acme/widgets/-/issues/12")

-- A fake machine: a repo at /repo with the pane sitting in /repo/cmd.
local function fake_env(overrides)
  local files = { ["/repo/cmd/main.go"] = "file", ["/repo/internal/x.go"] = "file", ["/repo/docs"] = "dir",
                  ["/home/me/notes.md"] = "file" }
  local env = {
    cwd = "/repo/cmd", home = "/home/me", rules = {}, commands = config.COMMANDS,
    editor_name = function(path) return path and path:match("%.md$") and "Zed" or "VS Code" end,
    kind_of = function(p) return files[p] end,
    has = function() return true end,
    exec = function(argv, opts)
      local cmd = table.concat(argv, " ")
      if cmd:find("rev%-parse") then return { ok = true, stdout = "/repo\n" } end
      if cmd:find("remote get%-url") then return { ok = true, stdout = "git@github.com:acme/widgets.git\n" } end
      if cmd:find("cat%-file") then
        local out = {}
        for hex in opts.stdin:gmatch("[^\n]+") do
          out[#out + 1] = hex == "3f2a9c1" and "3f2a9c1b8e7d6a5f4c3b2a1908f7e6d5c4b3a291 commit 210" or (hex .. " missing")
        end
        return { ok = true, stdout = table.concat(out, "\n") .. "\n" }
      end
      if cmd:find("show %-s") then
        return { ok = true, stdout = "3f2a9c1b8e7d6a5f4c3b2a1908f7e6d5c4b3a291\tFix the thing\n" }
      end
      if cmd:find("docker ps") then
        return { ok = true, stdout = "4f1c2d3e5a6b" .. string.rep("0", 52) .. "\tcache\tredis:7\n" }
      end
      return { ok = false, stdout = "" }
    end,
  }
  for k, v in pairs(overrides or {}) do env[k] = v end
  return env
end

local function resolved(text, env, rules)
  env = env or fake_env()
  if rules then env.rules = rules end
  return resolve.resolve(detect.scan(text, rules), env)
end

local function summary(items)
  local out = {}
  for _, item in ipairs(items) do out[#out + 1] = item.kind .. " " .. item.title end
  return out
end

local item = resolved("main.go:12:3: oops")[1]
check("file relative to pane dir", { item.kind, item.action.path, item.action.lnum, item.action.col, item.detail },
  { "file", "/repo/cmd/main.go", 12, 3, "Open in VS Code" })
check("file relative to repo root", resolved("internal/x.go:9: oops")[1].action.path, "/repo/internal/x.go")
check("git diff prefix", resolved("+++ b/internal/x.go")[1].action.path, "/repo/internal/x.go")
check("home file", resolved("see ~/notes.md")[1].action.path, "/home/me/notes.md")
check("missing file is dropped", summary(resolved("ghost.go:1: nope and and/or")), {})
check("directory", summary(resolved("../docs is here", fake_env({ cwd = "/repo/docs/sub",
  kind_of = function(p) return p == "/repo/docs/sub/../docs" and "dir" or nil end }))), { "dir ../docs" })
check("directory with a line number is dropped", summary(resolved("/repo/docs:12")), {})

item = resolved("Fixes #42")[1]
check("issue uses the remote", { item.kind, item.action.url }, { "issue", "https://github.com/acme/widgets/issues/42" })
check("issue without a repo is dropped", summary(resolved("Fixes #42", fake_env({
  exec = function() return { ok = false, stdout = "" } end }))), {})
check("repo issue without a repo assumes GitHub", resolved("golang/go#1", fake_env({
  exec = function() return { ok = false, stdout = "" } end }))[1].action.url, "https://github.com/golang/go/issues/1")

item = resolved("3f2a9c1 Fix the thing")[1]
check("commit", { item.kind, item.subtitle, item.copy, item.action.argv[#item.action.argv] },
  { "commit", "Fix the thing", "3f2a9c1b8e7d6a5f4c3b2a1908f7e6d5c4b3a291", "3f2a9c1b8e7d6a5f4c3b2a1908f7e6d5c4b3a291" })
check("unknown hex is dropped", summary(resolved("build abcdef7 done")), {})
item = resolved("started 4f1c2d3e5a6b")[1]
check("container by id", { item.kind, item.title, item.action.argv[1], item.action.keep_open },
  { "container", "cache", "docker", true })

item = resolved("NAMESPACE   NAME    READY   STATUS\nprod        api-1   1/1     Running")[1]
check("pod logs command", table.concat(item.action.argv, " "), "kubectl logs -f --tail=200 api-1 -n prod")

check("url item", resolved("https://example.com")[1].action, { type = "url", url = "https://example.com" })
check("port item", resolved("localhost:3000")[1].action.url, "http://localhost:3000")
check("docker ps row resolves to container and port", summary(resolved(ps)), { "container cache", "port 0.0.0.0:6379" })

local rules = { { pattern = "(%u%u+)%-(%d+)", url = "https://jira.example/browse/%1-%2", title = "Open in Jira" } }
item = resolved("PROJ-123", nil, rules)[1]
check("custom rule url", { item.action.url, item.detail }, { "https://jira.example/browse/PROJ-123", "Open in Jira" })

local here = resolve.context(fake_env({ kind_of = function(p) return p == "/repo/cmd" and "dir" or nil end }))
check("context items", summary(here), { "folder This folder", "repo This repository" })
check("context folder", { here[1].action.path, here[1].detail, here[1].subtitle }, { "/repo/cmd", "Open in VS Code", "/repo/cmd" })
check("context repo", here[2].action.url, "https://github.com/acme/widgets")
check("context without a repo", summary(resolve.context(fake_env({
  kind_of = function() return "dir" end, exec = function() return { ok = false, stdout = "" } end }))), { "folder This folder" })
check("context under home", resolve.context(fake_env({ cwd = "/home/me/work", kind_of = function() return "dir" end }))[1].subtitle, "~/work")
check("no context on a remote host", #resolve.context(fake_env({ remote = true })), 0)
check("context can be turned off", config.build{ context = false }.context, false)

check("same thing listed once", #resolved("main.go:1: a\n./main.go:1: b\nmain.go:1: c"), 2)

check("editor name follows the file", resolved("see ~/notes.md")[1].detail, "Open in Zed")
check("item data for handlers", resolved("main.go:12:3: oops")[1].data,
  { path = "/repo/cmd/main.go", lnum = 12, col = 3, text = "main.go:12:3" })
check("pod without a namespace has no -n", table.concat(
  resolved("NAME    READY   STATUS\napi-1   1/1     Running")[1].action.argv, " "), "kubectl logs -f --tail=200 api-1")
check("custom pod command", table.concat(resolved("NAME    READY   STATUS\napi-1   1/1     Running",
  fake_env({ commands = { pod = { "k9s", "--command", "pod/{pod}" }, commit = config.COMMANDS.commit,
                          container = config.COMMANDS.container } }))[1].action.argv, " "), "k9s --command pod/api-1")

---------------------------------------------------------------------------
-- config
---------------------------------------------------------------------------

local function build_error(opts)
  local ok, err = pcall(config.build, opts)
  return ok and "no error" or err
end

local cfg = config.build()
check("defaults", { cfg.editor, cfg.split, cfg.lines, cfg.ratio, cfg.newest_first }, { "auto", "right", 300, 0.5, true })
check("default commands", cfg.commands.container, config.COMMANDS.container)
cfg = config.build{ key = "cmd+shift+o", copy_key = "cmd+shift+y", keys = { clipboard = "cmd+shift+v" } }
check("key aliases", cfg.keys, { open = "cmd+shift+o", copy = "cmd+shift+y", clipboard = "cmd+shift+v" })
cfg = config.build{ commands = { pod = { "stern", "{pod}" } }, browser = "Firefox", split = "down" }
check("overrides", { cfg.commands.pod[1], cfg.commands.commit[1], cfg.browser, cfg.split }, { "stern", "git", "Firefox", "down" })
check("defaults are not changed by a build", config.defaults.split, "right")

check("unknown option", build_error{ edtor = "zed" }:match("unknown option \"edtor\"") ~= nil, true)
check("bad split", build_error{ split = "sideways" }, 'smart_links: split must be "right", "down", "left", or "up"')
check("bad ratio", build_error{ ratio = 1.5 }, "smart_links: ratio must be between 0 and 1")
check("bad key name", build_error{ keys = { paste = "x" } }, "smart_links: keys.paste isn't a shortcut. Use open, copy, or clipboard")
check("bad disable", build_error{ disable = { "links" } }:match('"links" isn\'t a kind') ~= nil, true)
check("bad command", build_error{ commands = { pods = { "x" } } }:match("commands.pods isn't used") ~= nil, true)
check("bad handler", build_error{ handlers = { url = "open" } }, "smart_links: handlers.url must be a function, not string")
check("bad editor table", build_error{ editor = { name = "X" } }:match("editor needs name") ~= nil, true)
check("rule without action", build_error{ rules = { { pattern = "x" } } }:match("rules%[1%] needs url") ~= nil, true)
check("rule with broken pattern", build_error{ rules = { { pattern = "(", url = "u" } } },
  "smart_links: rules[1].pattern isn't a valid Lua pattern")

check("fill", config.fill({ "a", "{x}", "pre-{y}" }, { x = "1", y = "2" }), { "a", "1", "pre-2" })
check("fill drops an empty flag pair", config.fill({ "logs", "-n", "{ns}", "{pod}" }, { pod = "p" }), { "logs", "p" })
check("fill keeps --flag=value before a gap", config.fill({ "--tail=5", "{ns}", "{pod}" }, { pod = "p" }), { "--tail=5", "p" })

print(string.format("smart_links: %d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
