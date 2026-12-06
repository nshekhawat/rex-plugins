# Smart Links for Rex

Act on what a terminal pane printed. Press a key, and Smart Links lists every
file reference, link, issue, commit, container and pod on screen in the
[Rex](https://www.superlogical.com/rex/docs/what-is-rex) command palette. Pick
one and it opens in the right place.

| On screen | Example | What picking it does |
| --- | --- | --- |
| File with a line | `./server/http.go:42:7`, `File "run.py", line 88`, `app.ts(12,5)` | Opens the file at that line in your editor |
| File or folder path | `~/.config/rex/init.lua`, `docs/` | Opens the file in your editor, or the folder in a new pane |
| URL | `https://example.com/docs` | Opens it in the browser |
| Local server | `localhost:8080`, `0.0.0.0:3000` | Opens `http://localhost:8080` in the browser |
| Issue or PR | `#123`, `golang/go#4321` | Opens it on the repo's host (GitHub, GitLab, Gitea) |
| Commit | `3f2a9c1` | Shows the commit in a new pane |
| Container | a row of `docker ps`, or a container id | Follows its logs in a new pane |
| Pod | a row of `kubectl get pods` | Follows its logs in a new pane |
| Your own patterns | `PROJ-123` | Opens a URL you define, or runs your function |

The list always ends with **This folder** (opens the pane's folder in your
editor) and, inside a git repo with a remote, **This repository** (opens its
page in the browser). So the picker has something to offer even in a new,
empty pane.

Only real things are listed. A path must exist, a hash must be a commit in the
pane's repo or a container id, and `#123` needs a git remote to point at. So
`12:30:45`, `and/or` and hex colours don't show up.

## Install

Needs Rex 1.0 or later on macOS.

```sh
git clone https://github.com/nshekhawat/rex-smart-links ~/.local/share/rex-smart-links
cd ~/.local/share/rex-smart-links
make install
```

`make install` runs the tests (they need `luajit` or any Lua 5.1; use
`./install.sh` to skip them), links `lua/smart_links` into `~/.config/rex/`,
adds a `require("smart_links").setup{...}` block to `~/.config/rex/init.lua`
(a backup is saved as `init.lua.before-smart-links` first), and reloads the
Rex config. `make uninstall` removes the link and the block.

To choose the editor and shortcut at install time:

```sh
SMART_LINKS_EDITOR=nvim SMART_LINKS_KEY='ctrl+a>u' make install
```

To update later, `git pull` in the clone and run `rex config reload`.

## Use

| Action | Default shortcut | What it does |
| --- | --- | --- |
| Smart Links: Open from Pane… | `cmd+shift+o` | Pick something in the focused pane and open it |
| Smart Links: Copy from Pane… | none | Pick something and copy it: the full path, full hash, or URL |
| Smart Links: Open Clipboard | none | Open what you last copied, such as text selected with the mouse |

All three are in the command palette under "Smart Links". The newest output is
listed first, and typing filters the list.

## Configure

Everything is set in the `setup{...}` block in `~/.config/rex/init.lua`. Run
`rex config reload` after a change. Every option is optional, and a mistake is
reported with what to fix. These are the defaults:

```lua
require("smart_links").setup{
  editor       = "auto",   -- which editor opens files; see Editors
  open_with    = {},       -- a different editor per file extension
  browser      = nil,      -- app that opens links; nil is your default browser
  keys         = {},       -- shortcuts; see Shortcuts
  lines        = 300,      -- how many lines from the bottom of the pane to scan
  split        = "right",  -- where new panes open: "right", "down", "left", or "up"
  ratio        = 0.5,      -- share of the space a new pane takes, between 0 and 1
  newest_first = true,     -- list the lowest line on screen first
  disable      = {},       -- kinds to leave out
  context      = true,     -- end the list with "This folder" and "This repository"
  commands     = {},       -- what runs for commits, containers, and pods
  handlers     = {},       -- replace what picking a kind does
  rules        = {},       -- your own patterns
}
```

The kinds are `url`, `port`, `file`, `dir`, `issue`, `commit`, `container`,
`pod`, `custom` (your own patterns), `folder` (This folder), and `repo`
(This repository).

### Shortcuts

```lua
keys = {
  open      = "cmd+shift+o",  -- Open from Pane
  copy      = "cmd+shift+y",  -- Copy from Pane
  clipboard = "ctrl+a>v",     -- Open Clipboard; a key sequence works too
},
```

Leave one out and that action has no shortcut. `key = "..."` is short for
`keys = { open = "..." }`. Keys are written the way
[Rex shortcuts](https://www.superlogical.com/rex/docs/customize/keyboard-shortcuts) are.

### Editors

| `editor` | Opens files in |
| --- | --- |
| `"auto"` | The first one installed, tried in this order: VS Code, Cursor, Zed, Windsurf, Sublime Text, VS Code Insiders, Neovim, Helix, Vim, then the default app |
| `"vscode"`, `"insiders"`, `"cursor"`, `"windsurf"` | VS Code, VS Code Insiders, Cursor, Windsurf |
| `"zed"`, `"sublime"` | Zed, Sublime Text |
| `"nvim"`, `"vim"`, `"helix"` | A new Rex pane running the editor |
| `"system"` | Whatever macOS opens that file type with |

App editors need their command-line tool installed (`code`, `cursor`, `zed`,
`subl`, and so on).

Use a different editor for some file types:

```lua
editor    = "nvim",
open_with = { png = "system", pdf = "system", md = "zed" },
```

Add an editor that isn't built in:

```lua
editor = {
  name = "IntelliJ IDEA",
  argv = function(file)  -- file.path, and file.lnum and file.col when known
    return { "idea", "--line", tostring(file.lnum or 1), file.path }
  end,
  -- pane = true,        -- for a terminal editor: run it in a new Rex pane
},
```

To use one by name in `open_with`, define it under `editors`:

```lua
editors   = { idea = { name = "IntelliJ IDEA", argv = function(file) return { "idea", file.path } end } },
open_with = { kt = "idea", java = "idea" },
```

### Browser

```lua
browser = "Firefox",  -- any app name `open -a` accepts
```

### Commands

Commits, containers and pods open in a new pane running a command. Replace
any of them. `{placeholders}` are filled in for the item you picked.

```lua
commands = {
  commit    = { "git", "show", "--stat", "{sha}" },                -- {sha}
  container = { "lazydocker" },                                    -- {id}, {name}
  pod       = { "stern", "{pod}", "-n", "{namespace}" },           -- {pod}, {namespace}
},
```

When a placeholder has no value, its argument is dropped along with the flag
in front of it, so `-n {namespace}` disappears for a pod listed without a
namespace.

### Handlers

For full control over a kind, give it a function. It replaces the built-in
behavior for that kind.

```lua
local links = require("smart_links")

links.setup{
  handlers = {
    -- Open commits on the web instead of in a pane.
    commit = function(item, ctx, default)
      links.open_url("https://github.com/acme/widgets/commit/" .. item.data.sha)
    end,

    -- Open folders in Finder.
    dir = function(item)
      rex.exec({ "open", item.data.path })
    end,

    -- Keep the built-in behavior, but only for some items.
    url = function(item, ctx, default)
      if item.data.url:find("internal.example.com", 1, true) then
        links.open_pane(ctx, { argv = { "curl", "-sS", item.data.url }, keep_open = true })
      else
        default()
      end
    end,
  },
}
```

`item.data` holds what was found:

| Kind | `item.data` |
| --- | --- |
| `url`, `port` | `url` |
| `file` | `path`, `lnum`, `col` |
| `dir` | `path` |
| `issue` | `url`, `host`, `repo`, `number` |
| `commit` | `sha`, `subject` |
| `container` | `id`, `name`, `image` |
| `pod` | `pod`, `namespace`, `status` |
| `custom` | `match`, `captures` |
| `folder` | `path` |
| `repo` | `url`, `host`, `repo` |

Every item also has `item.data.text`, the text as printed. These helpers do
what the built-in behavior does, with your settings applied:

| Helper | Does |
| --- | --- |
| `links.open_url(url)` | Opens a URL in the configured browser |
| `links.open_file(ctx, { path =, lnum =, col = })` | Opens a file in the configured editor |
| `links.open_pane(ctx, { argv =, cwd =, label =, keep_open = })` | Opens a pane beside the current one; a shell when `argv` is left out |

### Your own patterns

A rule is a [Lua pattern](https://www.lua.org/manual/5.1/manual.html#5.4.1)
and what to do with a match. In `url`, `%0` is the whole match and `%1` to `%9`
are the pattern's captures.

```lua
rules = {
  { pattern = "%u%u+%-%d+", title = "Open in Jira", icon = "tag",
    url = "https://jira.example.com/browse/%0" },

  { pattern = "run%-(%d+)", title = "Open CI run",
    url = "https://ci.example.com/runs/%1" },

  { pattern = "job/(%w+)", title = "Tail job log",
    run = function(match, captures, ctx)
      require("smart_links").open_pane(ctx, {
        argv = { "tail", "-f", "/var/log/jobs/" .. captures[1] .. ".log" },
      })
    end },
}
```

`icon` is one of Rex's picker icons: `document`, `folder`, `branch`,
`terminal`, `code`, `server`, `database`, `package`, `globe`, `link`,
`person`, `tag`, `clock`, `star`, `gear`, `plus`.

## Limits

- **It's a picker, not a click.** Rex tells plugins about clicks on URLs only,
  so text like `main.go:42` can't be made clickable. Select it with the mouse,
  copy it, and run "Smart Links: Open Clipboard" for a mouse-driven route.
- **Paths with spaces aren't detected.**
- **Remote sessions.** A Rex action runs on your Mac, so for a pane on another
  host Smart Links can't check that machine's files, git or docker. There it
  lists URLs, `owner/repo#123` references, your own rules, and rows of
  `docker ps` and `kubectl get pods` (their logs open in a pane on that host).
- **Issues open as `/issues/N`.** GitHub and Gitea send that to the pull
  request when `N` is one. GitLab keeps issues and merge requests apart, so a
  merge request number opens the issue with that number.

## Develop

```sh
make test   # unit tests for detection and resolution; needs luajit or any Lua 5.1
make live   # list what the picker would show for the pane you run it in
```

| File | Does |
| --- | --- |
| `lua/smart_links/detect.lua` | Finds candidates in text. Pure Lua, no I/O. |
| `lua/smart_links/resolve.lua` | Checks candidates against the filesystem, git and docker, and gives each an action. |
| `lua/smart_links/config.lua` | The options, their defaults, and the checks on them. Pure Lua. |
| `lua/smart_links/init.lua` | The Rex side: reads the pane, shows the picker, opens things. |
| `test/run.lua` | Unit tests with a fake filesystem and fake git. |
| `test/live.lua` | Runs the real pipeline against a pane of a running Rex. |

## License

MIT
