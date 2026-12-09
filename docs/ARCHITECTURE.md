# How it works

## The problem: context you pay for on every turn

An agent like Claude Code re-sends the **entire conversation** to the model on
every single turn. Read a 600-line file into the session and you don't pay for
those 600 lines once — you pay for them again on every message that follows,
until the session ends or gets compacted.

Long "read a lot, then act" sessions burn through usage limits this way. The
expensive part isn't the thinking, it's carrying the haystack.

## The fix: do it somewhere you don't pay for

A **lane** is a one-shot call to a *different* AI CLI that you already have
access to (Gemini, Cursor, a ChatGPT/Codex account, a paid Gemini web plan).
The lane does the big read — or a whole self-contained edit/run/commit task —
on **its** provider's quota and returns a short, cited answer or result. Your
session grows by five lines instead of six hundred, whether the lane just
answered a question or finished the subtask outright.

```
                 ┌─────────────────────────────────────────┐
   you  ───────▶ │  primary agent (Claude Code)            │
                 │  - keeps the conversation               │
                 │  - makes decisions, reviews results     │
                 │  - pushes, deploys, uses its own tools  │
                 └───────────────┬─────────────────────────┘
                                 │  "read this haystack, answer sharply"
                                 │   (or: "do this task end-to-end")
                 ┌───────────────▼─────────────────────────┐
                 │  a lane  (fire-and-return)              │
                 │  gemini-think / cursor-think /          │
                 │  codex-think / geminiweb-think          │
                 │  - reads / edits / runs / commits       │
                 │  - burns THAT provider's tokens         │
                 │  - prints ONLY the final answer         │
                 └─────────────────────────────────────────┘
                                 │  ~5 cited lines
                                 ▼
                    back into the primary agent's context
```

## Design rules

1. **Fire-and-return.** Each `*-think` wrapper runs the backend CLI once,
   strips the banner / tool-call transcript / progress chatter, and prints only
   the final answer to stdout. Failures go to stderr with the decisive line
   first. No interactive session, no state.

2. **General delegation, with push held back.** `codex-think`, `gemini-think`,
   and `cursor-think` can read, edit, run commands, and commit — the calling
   agent stays the manager and decides what to delegate. Push is where they
   differ: `codex-think` blocks it at the OS sandbox level (`-s workspace-write`
   + network access forced off), so `git push` fails outright regardless of
   what the model tries. `gemini-think`/`cursor-think` expose no per-call
   network-block flag, so their "never push" is prompt-instruction only — a
   should, not a guarantee. `geminiweb-think` is the exception: the raw Gemini
   web chat app has no file/shell/tool access at all, so it stays
   reasoning-only no matter what the prompt says. `LANE_READONLY=1` switches
   each CLI to its own read-only mode (`--approval-mode plan`, `--mode plan`,
   the `read-only` sandbox), and `lane-compare` always sets it.

3. **Uniform interface.** Every lane takes the same flags:
   `-C <dir>` (repo context), `-e low|medium|high` (effort → model), `-m <model>`
   (override), `-v` (raw output). So the calling agent picks a lane by task fit
   without relearning an interface.

4. **One shared ledger.** None of these providers lets the wrappers read the
   remaining quota, so each call appends a line to `usage.jsonl` (timestamp,
   lane, model, effort, exit status, duration, tokens where available; never
   the prompt or the answer). `lane-budget` reads that ledger against soft caps
   you set; `lane-guard` (called by every wrapper) enforces the verdict — a RED
   lane is **refused**, not merely discouraged.

5. **Dynamic selection.** There is no default lane and no default effort. The
   calling agent picks the lane whose strengths fit the task and the smallest
   effort that will get it right, and steps up only when the task is genuinely
   hard. See [LANES.md](LANES.md).

## What's in the box

| Path | Role |
|---|---|
| `bin/gemini-think` `bin/cursor-think` `bin/codex-think` `bin/geminiweb-think` | the four lanes |
| `bin/lane-compare` | fan one question to all lanes, print answers side by side |
| `bin/lane-budget` | GREEN / YELLOW / RED spend picture from the local ledger |
| `bin/lane-guard` | preflight gate every wrapper calls; refuses a RED lane |
| `bin/lane-cool` | manually park a lane RED when you know it's spent |
| `bin/lane-doctor` | offline setup check: what is ready, what to do next |
| `lib/lib.sh` | shared bash helpers: ledger append + rate-limit → cooldown |
| `lib/budget.py` `lib/record.py` | the weighted-scoring engine and ledger writer |
| `config/budgets.example.json` | starter soft caps — tune to your real plans |
| `secrets/*.env.example` | empty templates `install.sh` copies to `~/.config/secrets` |
| `claude/` | a CLAUDE.md snippet + two skills to make Claude Code use all this |
| `tests/run.sh` | offline tests with stub provider CLIs (run by CI) |

## Failure behaviour

- A call that fails with a rate or quota limit writes a **cooldown marker**
  (`cooldowns/<lane>` = epoch until clear). `lane-budget` reports it;
  `lane-guard` refuses the lane until it expires. Successful calls are not
  scanned.
- `lane-guard` **fails open**: if `lane-budget` is missing or broken, the call
  proceeds rather than wedging delegation over a tooling bug.
- `lane-compare` checks the lane list first, then runs every lane in parallel
  and never aborts the batch — a failed lane is marked `FAILED` in the report;
  the others still return.
