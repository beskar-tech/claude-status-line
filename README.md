# claude-status-line

A compact, colored [statusline](https://docs.claude.com/en/docs/claude-code/statusline) for [Claude Code](https://claude.com/claude-code) — model, reasoning effort, folder/branch, context meter, session cost, and time until your 5‑hour reset, all on one line.

![Statusline preview](screenshot.png)

```
◈ Opus 4.8 │ ↑ xhigh │ claude-status-line ⎇ main │ ▰▰▱▱▱▱▱▱▱▱ 21% · 213.9k/1.0M │ $95.81 │ ◷ 8m left
```

Every number comes straight from the authoritative JSON Claude Code passes on stdin, so it matches `/usage` and the in-app context meter (including 1M‑token windows) — no transcript scraping or reset estimation.

## What each segment shows

| Segment | Shows | Source (stdin field) |
|---|---|---|
| `◈ Opus 4.8` | active model | `.model.display_name` |
| `↑ xhigh` | reasoning effort (grey → blue → orange → magenta by level) | `.effort.level` (falls back to settings `.effortLevel`) |
| `claude-status-line ⎇ main` | current folder + git branch (`*` = uncommitted changes) | `.workspace.current_dir` + local `git` |
| `▰▰▱▱▱▱▱▱▱▱ 21% · 213.9k/1.0M` | context‑window usage (green → amber ≥50% → red ≥80%) | `.context_window.used_percentage` / `.total_input_tokens` / `.context_window_size` |
| `$95.81` | cumulative cost of the **current CLI session** | `.cost.total_cost_usd` |
| `◷ 8m left` | **exact** time to the 5‑hour session reset (teal → amber <1h → red <30m) | `.rate_limits.five_hour.resets_at` |

Each segment self-hides when its data is empty — no branch outside a repo, no effort if unset, no session-time segment if the CLI doesn't report a reset.

## Prerequisites

- **bash** — the script uses `< <(...)` process substitution, so it isn't POSIX `sh`.
- **jq** — `brew install jq` (macOS) or `apt install jq` (Debian/Ubuntu).
- `git`, `awk`, `date`, `tail`, `grep`, `seq` — all standard.
- A recent Claude Code (2.1.x+) that includes `context_window` and `rate_limits` in the statusline JSON. On older versions the context segment falls back to the session transcript and the session-time segment simply hides.

## Install

```bash
# 1. Grab the script
curl -fsSL https://raw.githubusercontent.com/beskar-tech/claude-status-line/main/statusline.sh \
  -o ~/.claude/statusline.sh
chmod +x ~/.claude/statusline.sh
```

Then register it in `~/.claude/settings.json` (merge this key into the existing JSON):

```json
{
  "statusLine": {
    "type": "command",
    "command": "~/.claude/statusline.sh",
    "padding": 0
  }
}
```

It renders on the next prompt — no restart needed.

> Prefer to clone? `git clone https://github.com/beskar-tech/claude-status-line.git`, then copy `statusline.sh` into `~/.claude/` (or point the `command` above at wherever you keep it).

## Customization

- **Colors** — edit the `c_*` variables at the top and the effort `case` block (256‑color codes, `38;5;N`).
- **Segments** — each is built as a `seg_*` variable near the bottom and joined into `line`. Reorder or drop them freely.
- **Context fallback limit** (only used when `.context_window` is absent) — `export CLAUDE_CONTEXT_LIMIT=1000000`.

## Test / debug

Capture one real payload (so you test against the exact schema your CLI emits), then feed it back in:

```bash
# Temporarily add as the first line after `input="$(cat)"`, trigger one render, then remove:
#   printf '%s' "$input" > ~/.claude/.last-stdin.json
cat ~/.claude/.last-stdin.json | ~/.claude/statusline.sh; echo
```

## Caveats

- **Session cost** is Claude Code's per-session figure. On a subscription/Max plan you pay a flat rate, so it's the **estimated API-equivalent value**, not money charged.
- **Field names can change between CLI versions.** The script reads `.context_window`, `.rate_limits.five_hour.resets_at`, and `.effort.level`. If a future version renames these, the affected segment falls back or hides — capture a fresh payload (see above) and adjust the `jq`.

For a deeper walkthrough of how the extraction works and why, see [`statusline-setup.md`](statusline-setup.md).

## Uninstall

Remove the `statusLine` key from `~/.claude/settings.json`, then optionally:

```bash
rm ~/.claude/statusline.sh
```

## License

MIT
