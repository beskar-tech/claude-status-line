# claude-status-line

A compact, colored [statusline](https://docs.claude.com/en/docs/claude-code/statusline) for [Claude Code](https://claude.com/claude-code) — model, reasoning effort, folder/branch, context meter, session cost, and time until your 5‑hour reset on one line, with the signed-in account's plan on the right.

![Statusline preview](screenshot.png)

```
◈ Opus 4.8 │ ↑ xhigh │ claude-status-line ⎇ main │ ▰▰▱▱▱▱▱▱▱▱ 21% · 213.9k/1.0M │ $95.81 │ ◷ 8m left        ⬢ TEAM · Acme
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
| `⬢ TEAM · Acme` | signed-in account's plan, right-aligned (see below) | `.oauthAccount` in `.claude.json` |

Each segment self-hides when its data is empty — no branch outside a repo, no effort if unset, no session-time segment if the CLI doesn't report a reset.

### Account badge

The badge on the right shows which account the session is signed in to, which helps when you keep several profiles (for example a work one under `CLAUDE_CONFIG_DIR` and a personal one):

| Account | Badge | Color |
|---|---|---|
| Enterprise organization | `⬢ ENTERPRISE · Acme Corp` | green |
| Team organization | `⬢ TEAM · Acme` | cyan |
| Personal plan (Max, Pro, …) | `⬢ PERSONAL · MAX` | violet |
| API key, Bedrock or Vertex (no signed-in account) | none | |

Only an organization's name is shown. A personal plan's organization is named after your email address, so it stays off screen.

The account is read from Claude Code's own `.claude.json`: `$CLAUDE_CONFIG_DIR/.claude.json` when that variable is set, and `~/.claude.json` (beside `~/.claude`, not inside it) for the default profile. A copy of the script installed inside a profile's config dir checks that dir first.

The badge is pushed to the right edge using the terminal's width. Claude Code draws the status line 2 columns in from each side, so the script fills the line to the terminal width minus 4; anything longer would be cut off with `…`. If the badge still ends in `…`, or stops short of the edge, adjust that margin with `CLAUDE_STATUSLINE_MARGIN` (default `4`), or fix the width itself with `CLAUDE_STATUSLINE_COLS`. When the width can't be found or the line is too long, the badge joins the line as one more segment.

## Prerequisites

- **bash** — the script uses `< <(...)` process substitution, so it isn't POSIX `sh`.
- **jq** — `brew install jq` (macOS) or `apt install jq` (Debian/Ubuntu).
- `git`, `awk`, `date`, `tail`, `grep`, `seq`, `sed`, `tr`, `wc`, `ps`, `stty` — all standard.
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

## now-band: what's going on, above the prompt

The status line says *where* you are. `now-band` is a separate Claude Code plugin, in [`now-band/`](now-band/), that says *what is happening*: a grey band with white text just above the prompt box, so coming back from another window you can tell at a glance what the session is doing and whether it needs you.

```
 tldr: we are adding a session summary line to the prompt band
 ❯ LGTM, go ahead
 ◐ Nothing needed from you right now, 2 sub-agents working: Review diff, Search logs  ·  9 steps  ·  31s
```

| Line | Shows |
|---|---|
| `tldr:` | one line on the session's overall task, written by Haiku from your last few prompts and Claude's last reply after each turn (so a bare "yes" or "LGTM" still makes sense). Until it arrives, or if the call fails, the first sentence of Claude's reply |
| `❯` | the last prompt you typed |
| `●` | what Claude is doing right now: `Thinking…`, `Running: <command>`, `Editing <file>`, `Searching code for …`, `Delegating: …`, `Waiting for your answer`, … with a step count |
| `◐` | nothing is needed from you yet: sub-agents are still running, or Claude's reply said so ("I'll bring you each plan as it finishes"), with what happens next |
| `✓` / `!` | the turn finished and Claude wants something from you (`Waiting for you: approve the revised plan`, with steps and time), or was interrupted or stopped on an error |

Each turn adds one small Haiku call for the tldr, counted in `/cost`. The band hides until you have typed a prompt; collapse it with `ctrl+x ctrl+a`.

### Install

At the prompt of a Claude Code terminal session:

```
/plugin install now-band --marketplace beskar-tech/claude-status-line
```

Answer `y` to add the marketplace, then pick a scope (user scope is first; press Enter). From a shell instead:

```bash
claude plugin install now-band --marketplace beskar-tech/claude-status-line
```

In the desktop app, where `/plugin` does not run: click **+** next to the prompt box, then **Plugins**, **Add marketplace** with `beskar-tech/claude-status-line`, then **Add plugin**.

The band appears in the session it was installed in from then on, and in every session after that.

## Uninstall

Remove the `statusLine` key from `~/.claude/settings.json`, then optionally:

```bash
rm ~/.claude/statusline.sh
```

To remove the band: `claude plugin uninstall now-band`.

## License

MIT
