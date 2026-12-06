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

Only real things are listed. A path must exist, a hash must be a commit in the
pane's repo or a container id, and `#123` needs a git remote to point at. So
`12:30:45`, `and/or` and hex colours don't show up.

## Install

Needs Rex 1.0 or later on macOS.

```sh
git clone <this repo> ~/git/rex-smart-links
cd ~/git/rex-smart-links
make install
```

`make install` runs the tests, links `lua/smart_links` into `~/.config/rex/`,
adds a `require("smart_links").setup{...}` block to `~/.config/rex/init.lua`
(a backup is saved as `init.lua.before-smart-links` first), and reloads the
Rex config. `make uninstall` removes the link and the block.

To choose the editor and shortcut at install time:

```sh
SMART_LINKS_EDITOR=nvim SMART_LINKS_KEY='ctrl+a>u' make install
```

## Use

| Action | Default shortcut | What it does |
| --- | --- | --- |
| Smart Links: Open from Pane… | `cmd+shift+o` | Pick something in the focused pane and open it |
| Smart Links: Copy from Pane… | none | Pick something and copy it: the full path, full hash, or URL |
| Smart Links: Open Clipboard | none | Open what you last copied, such as text selected with the mouse |

All three are in the command palette under "Smart Links". The newest output is
listed first, and typing filters the list.

## Configure

Edit the block in `~/.config/rex/init.lua`, then run `rex config reload`.

```lua
require("smart_links").setup{
  editor   = "vscode",       -- "vscode", "cursor", "zed", or "nvim" (opens in a Rex pane)
  key      = "cmd+shift+o",  -- shortcut for Open from Pane
  copy_key = "cmd+shift+y",  -- shortcut for Copy from Pane (none by default)
  lines    = 300,            -- how many lines from the bottom of the pane to scan
  split    = "right",        -- where new panes open: "right" or "down"
  disable  = { "dir" },      -- kinds to leave out: url, port, file, dir, issue, commit, container, pod
  rules    = {},             -- your own patterns, below
}
```

Another editor:

```lua
editor = {
  name = "Sublime Text",
  argv = function(file)  -- file.path, and file.lnum and file.col when known
    return { "subl", file.path .. ":" .. (file.lnum or 1) }
  end,
  -- pane = true,        -- for a terminal editor: run it in a new Rex pane
}
```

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
      rex.session.new_split{
        anchor_id = ctx.block_id, direction = "horizontal", side = "after", focus = true,
        layout = rex.layout.block{
          flavor = "com.superlogical.terminal.shell",
          options = { command = { "tail", "-f", "/var/log/jobs/" .. captures[1] .. ".log" } },
        },
      }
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
| `lua/smart_links/init.lua` | The Rex side: reads the pane, shows the picker, opens things. |
| `test/run.lua` | Unit tests with a fake filesystem and fake git. |
| `test/live.lua` | Runs the real pipeline against a pane of a running Rex. |

## License

MIT
