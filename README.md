# spread-your-claudes

[![CI](https://github.com/lucasjamesss/spread-your-claudes/actions/workflows/ci.yml/badge.svg)](https://github.com/lucasjamesss/spread-your-claudes/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-black.svg)](LICENSE)

Shell wrappers that let a coding agent, such as Claude Code, hand large reads
and self-contained tasks to other AI command-line tools: the Gemini CLI, the
Cursor Agent CLI, the Codex CLI and, optionally, the Gemini web app. Each call
runs on that provider's quota and prints only the final answer, so the calling
agent's context grows by a short answer instead of by the files that were read.

## Why

Claude Code sends the whole conversation to the model on every turn. A 600-line
file read early in a session is sent again with every later message, until the
session ends or is compacted. When the agent only needs a few facts from that
file, another tool can read it and return those facts with `file:line`
references. The session then carries the short answer, not the file.

Each wrapper is a one-shot command: no daemon, no server, no open ports. The
code is bash and the Python 3 standard library. The optional Gemini web lane
also needs the `gemini_webapi` package.

## What is included

| Command | What it does |
|---|---|
| `gemini-think` | Runs the Gemini CLI with an AI Studio API key (free tier available). Large context window. |
| `cursor-think` | Runs the Cursor Agent CLI on your Cursor plan. Codebase search and a choice of models. |
| `codex-think` | Runs the Codex CLI on your ChatGPT plan, in Codex's sandbox with network access off. |
| `geminiweb-think` | Optional. Talks to the Gemini web app with your browser cookies through an unofficial client. Chat only: no file or shell access. |
| `lane-compare` | Sends one question to several lanes in parallel and prints the answers side by side. |
| `lane-budget` | Shows each lane's recent use against the caps in `budgets.json`, as GREEN, YELLOW or RED. |
| `lane-guard` | Runs before every lane call and refuses a RED lane. |
| `lane-cool` | Marks a lane RED for a number of minutes, or clears it. |
| `lane-doctor` | Checks your setup offline and prints the next step for each lane. |

`claude/` holds a `CLAUDE.md` snippet and two Claude Code skills that tell the
agent when and how to use the lanes.

## Requirements

- macOS or Linux, bash 3.2 or newer, and Python 3. Windows is not supported.
- At least one provider CLI, installed and signed in: the
  [Gemini CLI](https://github.com/google-gemini/gemini-cli) with an
  [AI Studio key](https://aistudio.google.com/apikey), the Cursor Agent CLI
  (`cursor-agent`), or the Codex CLI (`codex`).
- Each lane uses your own account with that provider and is subject to its
  terms and limits.

## Install

```bash
git clone https://github.com/lucasjamesss/spread-your-claudes
cd spread-your-claudes
./install.sh
lane-doctor
```

`install.sh`:

- links the commands in `bin/` into `~/.local/bin` (`PREFIX=~/bin ./install.sh`
  to use another folder, `./install.sh --copy` to copy instead of linking);
- copies the budget engine into `~/.local/share/claude-lanes`;
- copies a starter `budgets.json` into `~/.config/claude-lanes` (or
  `$XDG_CONFIG_HOME/claude-lanes`);
- creates empty secret files, mode 600, in `~/.config/secrets`.

It can be re-run, never overwrites your config or secrets, and makes no network
calls. The wrappers start other agents with your credentials, so read them
before you install (about 1,600 lines of bash and Python in `bin/`, `lib/` and
the install scripts), or check out a commit you have reviewed.

To remove everything: `./uninstall.sh` removes the commands and the budget
engine. `./uninstall.sh --purge` also deletes `budgets.json`, the ledger and the
cooldowns. Neither touches `~/.config/secrets`.

### Set up with Claude Code instead

Open Claude Code in any folder and paste:

> Set up spread-your-claudes for me from https://github.com/lucasjamesss/spread-your-claudes. Clone it, run `./install.sh`, then run `lane-doctor` and walk me through whatever it says is missing. Start with the Gemini lane. Set `LANE_READONLY=1` so lanes only read and answer.

## Set up a lane

You need only one lane.

| Lane | Setup |
|---|---|
| `gemini-think` | `npm install -g @google/gemini-cli`, then put an [AI Studio key](https://aistudio.google.com/apikey) after `GEMINI_API_KEY=` in `~/.config/secrets/gemini.env`. |
| `cursor-think` | Install the Cursor Agent CLI and run `cursor-agent login`, or set `CURSOR_API_KEY` in `~/.config/secrets/cursor.env`. |
| `codex-think` | Install the Codex CLI and sign in with your ChatGPT account. |
| `geminiweb-think` | Optional and unofficial. Read [docs/COOKIES.md](docs/COOKIES.md) first. |

Then check it:

```bash
lane-doctor
gemini-think "reply with one word: PONG"
lane-budget
```

Per-lane details, the effort-to-model table and troubleshooting:
[docs/LANES.md](docs/LANES.md).

## Usage

```
<lane> [-C dir] [-e low|medium|high] [-m model] [-v] "<task>"
```

- `-C dir`: run in this directory (default: the current one).
  `geminiweb-think` accepts and ignores it.
- `-e`: effort. Each lane maps it to a model or reasoning level.
  `codex-think` also accepts `ultra`.
- `-m model`: use this model ID instead.
- `-v`: print the raw CLI output, for debugging.
- The answer goes to stdout. Errors go to stderr, most useful lines first.

```bash
# Find something in an unfamiliar repo
cursor-think -C ~/src/bigapp "Where is request signing implemented, and with which algorithm? Cite files."

# Summarise a large file without reading it into your own session
gemini-think -C ~/src/bigapp "Summarise the breaking changes in CHANGELOG.md, grouped by area."

# Hard reasoning on a plan with tight limits: use -e high only when needed
codex-think -C . -e high "Is the new lock ordering in worker.rs deadlock-free? Walk the acquire order."

# Hand off a self-contained change; review the commit afterwards
codex-think -C ~/src/app "Fix the failing test in tests/test_dates.py, run the tests, and commit."

# Cross-check an answer that matters (every lane runs read-only, in parallel)
lane-compare -C . "Does this repo validate redirect targets against an allowlist? Cite the check."
```

### Read-only mode

By default a lane may edit files, run commands and commit in the `-C`
directory. Set `LANE_READONLY=1` to allow reading and answering only. Each
wrapper then switches its CLI to that CLI's own read-only mode:

| Lane | Default | `LANE_READONLY=1` |
|---|---|---|
| `gemini-think` | `--approval-mode yolo`: edits and commands are auto-approved | `--approval-mode plan` (read-only) |
| `cursor-think` | `--force`: commands are auto-approved | `--mode plan` (read-only), without `--force` |
| `codex-think` | `workspace-write` sandbox, network off | `read-only` sandbox, network off |
| `geminiweb-think` | no file or shell access | no change |

The enforcement comes from each CLI; this project adds no sandbox of its own.
`lane-compare` always sets `LANE_READONLY=1`. `0`, `false`, `no` and `off`
count as off.

### Use from Claude Code

```bash
cat claude/CLAUDE.md.snippet >> ~/.claude/CLAUDE.md
cp -r claude/skills/delegate-mode claude/skills/lane-compare ~/.claude/skills/
```

- The `CLAUDE.md` snippet tells Claude when to use a lane, how to pick one, and
  to run `lane-budget` first.
- The `delegate-mode` skill is a session mode: Claude sends big reads and
  self-contained subtasks to lanes, and keeps decisions, pushes and deploys.
- The `lane-compare` skill sends one question to several lanes and writes up
  where they agree and differ.

The wrappers are ordinary commands, so any agent, script or shell can call them.

## Budgets and rate limits

None of these providers lets the wrappers read your remaining quota, so each
call is recorded in a local ledger and compared with caps that you set.

- Every call appends one line to `~/.local/share/claude-lanes/usage.jsonl`:
  time, lane, model, effort, exit status, duration, and token counts where the
  CLI reports them.
- `lane-budget` scores each lane over its rolling window. Calls are weighted by
  effort: low and default 1, medium 2, high 3, ultra 5 (`codex` counts default
  as 2). Above `yellow_pct` of `soft_cap_calls` the lane is YELLOW; above
  `red_pct` it is RED.
- A lane is also RED during a cooldown, and when its last call is more recent
  than `min_spacing_secs` (60 seconds for `codex` in the starter config).
- Every wrapper runs `lane-guard` first. It refuses a RED lane with exit code 3
  and warns on a YELLOW one. `LANE_FORCE=1` overrides it. If `lane-budget`
  itself is missing or broken, `lane-guard` lets the call through.
- When a call fails and its output shows a rate or quota limit, the wrapper
  writes a cooldown that ends when the provider says ("retry in 38s", "try
  again at 2:54 PM"), or after 15 minutes. `lane-cool <lane> <minutes>` sets one
  by hand and `lane-cool <lane> clear` removes it.
- The caps in the starter `budgets.json` are guesses, not your providers' real
  limits. Edit `~/.config/claude-lanes/budgets.json` to match your plans.

Example output, from a made-up ledger:

```console
$ lane-budget
LANE      STATUS  WEIGHTED      RAW   WIN   FAIL  LAST    NOTE / REASON
codex     [RED]   5/10 (50.0%)  2     5h    1     2400s   cooldown 2099s  COOLDOWN ~34m (until 2026-12-09 13:22)
cursor    [grn]   4/300 (1.3%)  3     720h  1     2h      Monthly request quota, plan-dependent. Set soft_cap_
gemini    [grn]   6/200 (3.0%)  5     24h   1     3h      AI Studio API key, free tier: per-day + per-minute r
geminiweb [grn]   4/150 (2.7%)  2     5h    0     1800s   Gemini WEB APP on a paid plan (cookie auth) -- a sep
```

More detail: [docs/BUDGETING.md](docs/BUDGETING.md).

## Configuration

| Variable | Default | Purpose |
|---|---|---|
| `LANE_READONLY` | off | `1`: read-only mode (see above) |
| `LANE_FORCE` | off | `1`: call a RED lane anyway |
| `LANE_COMPARE_LANES` | `codex,gemini,cursor,geminiweb` | default lanes for `lane-compare` |
| `CLAUDE_LANES_DIR` | `~/.local/share/claude-lanes` | budget engine, ledger and cooldowns |
| `CLAUDE_LANES_CONFIG` | `${XDG_CONFIG_HOME:-~/.config}/claude-lanes/budgets.json` | budget config |
| `GEMINI_THINK_SECRETS`, `CURSOR_THINK_SECRETS`, `GEMINIWEB_THINK_SECRETS` | `~/.config/secrets/gemini.env`, `cursor.env`, `gemini-web.env` | secrets file for each lane |
| `PREFIX` | `~/.local/bin` | where `install.sh` links the commands |

## Limits

- Lanes do not share your agent's context. Ask self-contained questions and name
  the files or directory to look at.
- Answers can be wrong. Ask for `file:line` evidence, check what matters, or
  cross-check with `lane-compare`.
- The ledger is a local count. It does not see use outside these wrappers, such
  as the providers' own apps, and the starter caps are guesses.
- Model IDs change. Each wrapper maps `-e` to a model in a `case` block; if a
  provider rejects a name, pass `-m` or edit the block.
- The wrappers parse each CLI's output. A CLI update can break that; `-v` shows
  the raw output.
- `LANE_READONLY` on `gemini-think` needs a Gemini CLI that lists `plan` under
  `--approval-mode` in `gemini --help`.
- `geminiweb-think` uses an unofficial client and browser cookies. It can stop
  working without notice and may break Google's terms of service. See
  [docs/COOKIES.md](docs/COOKIES.md).
- Developed and tested on macOS. CI also runs the offline tests on Ubuntu.

## Security and privacy

- A lane sends your prompt and the files it reads to that provider, the same as
  using its CLI directly. Do not point a lane at code you may not share with
  that provider, or at files that hold secrets.
- By default `gemini-think` and `cursor-think` auto-approve their own file edits
  and shell commands in the `-C` directory. A malicious file in that directory
  (prompt injection) could make them run commands. Use `LANE_READONLY=1`, or
  `codex-think` in its sandbox, for code you do not trust.
- "Do not push" is enforced only for `codex-think`, whose sandbox has network
  access off. For `gemini-think` and `cursor-think` it is an instruction in the
  prompt.
- Keys and cookies live in `~/.config/secrets/*.env`, mode 600, outside the
  repo. The wrappers source these files with bash, so keep them to `NAME=value`
  lines. `lane-doctor` checks that a value is set but never prints it.
  `.gitignore` excludes `*.env` files.
- The `geminiweb-think` cookies are a live login to your Google account. Treat
  them like a password. [docs/COOKIES.md](docs/COOKIES.md) shows how to store
  them without printing them.
- The ledger stores no prompts or answers.
- The wrappers have no telemetry and make no network calls of their own. The
  provider CLIs, and `gemini_webapi` for the web lane, do.

## Tests

```bash
tests/run.sh
```

The tests run offline: stubs replace the provider CLIs and `HOME` points at a
temp folder, so your real config, secrets and ledger are not touched. CI runs
them on Ubuntu and macOS, plus `shellcheck` at warning level.

## Contributing

Issues and pull requests are welcome, for example new lanes, model-ID updates,
and parsing fixes when a provider CLI changes. Keep the wrappers to bash and the
Python standard library, and run `tests/run.sh` before you open a pull request.

## License

MIT. See [LICENSE](LICENSE).

Not affiliated with Anthropic, Google, OpenAI or Cursor. Claude, Gemini, Codex
and Cursor are trademarks of their owners.
