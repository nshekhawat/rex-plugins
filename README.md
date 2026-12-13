# Rex Plugins

Plugins for the [Rex](https://www.superlogical.com/rex/docs/what-is-rex)
terminal. Each one adds actions to the command palette, and every option is
set from `~/.config/rex/init.lua`.

| Plugin | What it does |
| --- | --- |
| [Smart Links](docs/smart-links.md) | Lists the files, links, issues, commits, containers and pods a pane printed, and opens the one you pick in the right place. |
| [Explain](docs/explain.md) | Sends text you copied from a pane to an agent of your choice (Claude Code, Ollama, pi, anything that reads a prompt) and shows the answer in a floating pane. |

## Install

Needs Rex 1.0 or later on macOS.

```sh
git clone https://github.com/nshekhawat/rex-plugins ~/.local/share/rex-plugins
cd ~/.local/share/rex-plugins
make install                  # every plugin
./install.sh explain          # or only the ones you name
```

`make install` runs the tests (they need `luajit` or any Lua 5.1), then for
each plugin links `lua/<plugin>` into `~/.config/rex/` and adds a
`require("<plugin>").setup{...}` block to `~/.config/rex/init.lua`. A backup
is saved as `init.lua.before-rex-plugins` first, and the Rex config is
reloaded. Running it again leaves blocks already there as they are.

`./install.sh uninstall` removes every plugin's link and block, and
`./install.sh uninstall explain` removes only the ones named.

To update later, `git pull` in the clone and run `rex config reload`.

## Develop

```sh
make test   # unit tests for every plugin; no Rex needed
make live   # list what Smart Links would show for the pane you run it in
```

Each plugin keeps its Rex calls in `lua/<plugin>/init.lua` and the rest in
plain Lua modules that the tests load directly. The plugin pages list their
files.

## License

MIT
