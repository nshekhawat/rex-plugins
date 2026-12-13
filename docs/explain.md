# Explain

Ask an agent about text in your terminal. Select an error, copy it, press a
key, and the answer appears in a floating pane as the agent writes it.

Explain doesn't come with an agent. You list the commands it may use, such as
Claude Code, pi, OpenCode, Ollama, `llm`, or a script of your own, and pick
one as the default. Any command that reads a prompt works.

## Use

| Action | Default shortcut | What it asks |
| --- | --- | --- |
| Explain: Explain Selection | `cmd+shift+e` | What the text means, its likely cause, and what to do next |
| Explain: Why Did This Fail | none | The cause and the fix, given the text plus the pane's folder and recent output |
| Explain: Turn into Regex | none | A regular expression that matches lines like the selected ones |
| Explain: Summarize | none | A short summary of a log or command output |
| Explain: Ask About Selection… | `cmd+shift+k` | Your own question, typed into the palette |

1. Select text in a pane and copy it with <kbd>Cmd</kbd>+<kbd>C</kbd>.
2. Press the shortcut, or find the action under "Explain" in the command
   palette.
3. Read the answer in the floating pane, then close the pane.

The pane's first line names the prompt, the agent, and the start of the text
that was sent, so you can tell if the clipboard held something else.

Explain reads the clipboard rather than the selection because Rex doesn't let
a palette action read the selection. The shortcuts above are what
`install.sh` writes; change them in `keys`.

## Configure

Everything is set in the `setup{...}` block in `~/.config/rex/init.lua`. Run
`rex config reload` after a change. A mistake is reported with what to fix.

```lua
require("explain").setup{
  agents = {
    claude = { "claude", "-p", "--no-session-persistence", "--tools", "" },
    local_model = { "ollama", "run", "llama3.2" },
  },
  agent  = "claude",        -- the default; leave it out to be asked each time
  keys   = { explain = "cmd+shift+e", ask = "cmd+shift+k" },
  prompts = {},             -- change, add, or remove prompts
  ask    = true,            -- show "Ask About Selection…"
  lines  = 80,              -- lines of pane output sent with {output}
  bounds = { 0.12, 0.08, 0.76, 0.8 },  -- floating pane: x, y, width, height, as fractions of the window
}
```

### Agents

An agent is a command, written as a list of arguments. Explain sends the
prompt to its stdin. A tool that wants the prompt as an argument gets it in
place of an argument that is exactly `"{prompt}"`.

```lua
agents = {
  -- Claude Code, without tools: it answers and can't run anything.
  claude   = { "claude", "-p", "--no-session-persistence", "--tools", "" },
  -- A different model through Claude Code.
  haiku    = { "claude", "-p", "--model", "haiku", "--tools", "" },
  pi       = { "pi", "-p" },
  opencode = { "opencode", "run", "{prompt}" },
  ollama   = { "ollama", "run", "qwen3-coder" },
  llm      = { "llm", "-m", "gpt-4o-mini" },
  -- Anything else: a script that reads stdin.
  mine     = { "/Users/me/bin/ask" },
},
agent = "claude",
```

- With one agent, it is the default.
- With several and no `agent`, each request asks which one to use.
- To render Markdown, pipe through a renderer:
  `{ "sh", "-c", "claude -p --tools '' | glow -" }`.
- The agent runs in the pane's folder, as you, with your login shell's
  environment. Rex's own variables are removed, so an agent can't drive your
  panes.
- Whether the answer appears word by word depends on the tool. `ollama run`
  and `llm` print as they go, while `claude -p` prints the answer when it is
  done.

### Prompts

Each prompt is an action. Change a built-in prompt by its name (`explain`,
`why_failed`, `regex`, `summarize`), add your own, or remove one with
`false`:

```lua
prompts = {
  summarize = false,
  regex = { title = "Regex (PCRE)" },
  explain = { agent = "ollama" },   -- this prompt always uses this agent
  k8s = {
    title  = "Explain Kubernetes Event",
    prompt = "Explain this Kubernetes event and how to fix it:\n\n{selection}",
  },
},
keys = { k8s = "cmd+shift+8" },
```

A new prompt needs `title` and `prompt`. Its action is "Explain: <title>",
and its name is what `keys` uses. In the prompt text:

| Placeholder | Becomes |
| --- | --- |
| `{selection}` | The copied text, fenced as a code block. Added at the end when left out. |
| `{output}` | The last `lines` lines of the pane, fenced. The pane is only read when this is used. |
| `{cwd}` | The pane's folder |
| `{question}` | What was typed, in "Ask About Selection…" |

## Limits

- **Copy first.** Text that's only selected isn't sent; copy it. The header
  line shows what was sent.
- **What leaves your Mac.** The copied text, and the pane's output for
  `{output}` prompts, go to whichever agent you chose. A local model such as
  Ollama keeps them on your machine.
- **Sessions on this Mac only.** For a pane on another host, the copied text
  and the agent are on your Mac, so Explain says so and stops.

## Develop

| File | Does |
| --- | --- |
| `lua/explain/core.lua` | The options, their checks, and building prompts. Pure Lua. |
| `lua/explain/init.lua` | The Rex side: reads the clipboard and pane, and opens the floating pane. |
| `lua/explain/run.sh` | Runs the agent in the pane and reports how it ended. |
| `test/explain.lua` | Unit tests for core.lua and run.sh. |
