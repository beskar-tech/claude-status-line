#!/usr/bin/env bash
# Claude Code statusline — model · effort · folder/branch · context meter · cost · session time left
# Reads the status JSON on stdin and renders one compact, colored line.
# Uses the authoritative fields Claude Code provides (context_window, rate_limits,
# effort) with light fallbacks for older CLI versions.

input="$(cat)"

# ---- palette (256-color) ----------------------------------------------------
esc=$'\033'
reset="${esc}[0m"; bold="${esc}[1m"; dim="${esc}[2m"
c_model="${esc}[38;5;208m"   # orange accent
c_sep="${esc}[38;5;240m"     # grey divider
c_dir="${esc}[38;5;39m"      # bright blue
c_branch="${esc}[38;5;108m"  # muted green
c_num="${esc}[38;5;245m"     # light grey
c_cost="${esc}[38;5;221m"    # gold
c_time="${esc}[38;5;109m"    # muted teal
c_ent="${esc}[38;5;118m"     # enterprise badge green
c_team="${esc}[38;5;81m"     # team badge cyan
c_pers="${esc}[38;5;141m"    # personal badge violet

sep=" ${c_sep}│${reset} "

# ---- extract stdin fields ---------------------------------------------------
# Join with the unit separator (0x1f, non-whitespace) instead of @tsv: a tab is
# IFS-whitespace, so `read` would collapse empty middle fields and shift later
# ones. Every element must be a string, so numbers are piped through tostring.
IFS=$'\037' read -r model cwd cost effort ctx_pct ctx_used ctx_size reset_at transcript < <(
  printf '%s' "$input" | jq -r '
    [ (.model.display_name // "Claude"),
      (.workspace.current_dir // .cwd // "."),
      (.cost.total_cost_usd // 0 | tostring),
      (.effort.level // .effortLevel // ""),
      (.context_window.used_percentage // "" | tostring),
      (.context_window.total_input_tokens // "" | tostring),
      (.context_window.context_window_size // "" | tostring),
      (.rate_limits.five_hour.resets_at // "" | tostring),
      (.transcript_path // "") ] | join("\u001f")' 2>/dev/null
)
[ -z "$model" ] && model="Claude"
[ -z "$cwd" ] && cwd="$PWD"

# ---- reasoning effort (stdin if present, else settings precedence) ----------
if [ -z "$effort" ]; then
  for _f in "$cwd/.claude/settings.local.json" "$cwd/.claude/settings.json" "$HOME/.claude/settings.json"; do
    [ -f "$_f" ] || continue
    effort="$(jq -r '.effortLevel // empty' "$_f" 2>/dev/null)"
    [ -n "$effort" ] && break
  done
fi
effort="$(printf '%s' "$effort" | tr '[:upper:]' '[:lower:]')"

# ---- folder + git branch ----------------------------------------------------
folder="$(basename "$cwd")"
branch="$(git -C "$cwd" rev-parse --abbrev-ref HEAD 2>/dev/null)"
dirty=""
if [ -n "$branch" ]; then
  git -C "$cwd" diff --quiet --ignore-submodules HEAD 2>/dev/null || dirty="*"
fi

# ---- humanize a token count (1234 -> 1.2k, 1000000 -> 1.0M) ------------------
humanize() {
  awk -v n="$1" 'BEGIN{
    if (n >= 1000000) printf "%.1fM", n/1000000;
    else if (n >= 1000) printf "%.1fk", n/1000;
    else printf "%d", n;
  }'
}

# ---- context-window usage ---------------------------------------------------
# Prefer the authoritative context_window field (handles 1M windows); fall back
# to the transcript's last usage object for older CLI versions.
if [ -n "$ctx_pct" ]; then
  pct="$ctx_pct"
  used_h="$(humanize "${ctx_used:-0}")"
  limit_h="$(humanize "${ctx_size:-0}")"
else
  limit="${CLAUDE_CONTEXT_LIMIT:-200000}"
  used=0
  if [ -n "$transcript" ] && [ -f "$transcript" ]; then
    last_usage="$(tail -n 150 "$transcript" 2>/dev/null | grep '"usage"' | tail -1)"
    if [ -n "$last_usage" ]; then
      used="$(printf '%s' "$last_usage" | jq -r '
        (.message.usage // .usage) as $u
        | (($u.input_tokens // 0) + ($u.cache_read_input_tokens // 0)
           + ($u.cache_creation_input_tokens // 0)) // 0' 2>/dev/null)"
      [ -z "$used" ] && used=0
    fi
  fi
  pct=$(( used * 100 / limit ))
  used_h="$(humanize "$used")"
  limit_h="$(humanize "$limit")"
fi
[ "$pct" -gt 100 ] && pct=100

# bar (10 cells) + fill color by pressure
filled=$(( pct / 10 ))
if   [ "$pct" -ge 80 ]; then c_bar="${esc}[38;5;203m";   # red
elif [ "$pct" -ge 50 ]; then c_bar="${esc}[38;5;179m";   # amber
else                          c_bar="${esc}[38;5;114m"; fi # green
bar=""
for i in $(seq 1 10); do
  if [ "$i" -le "$filled" ]; then bar="${bar}▰"; else bar="${bar}▱"; fi
done

# ---- session cost -----------------------------------------------------------
cost_fmt="$(awk -v c="$cost" 'BEGIN{printf "%.2f", c}')"

# ---- session window: exact reset from rate_limits.five_hour.resets_at -------
remaining_seg=""
if [ -n "$reset_at" ]; then
  rem=$(( reset_at - $(date +%s) ))
  [ "$rem" -lt 0 ] && rem=0
  rh=$(( rem / 3600 )); rm=$(( (rem % 3600) / 60 ))
  if   [ "$rem" -lt 1800 ]; then c_rem="${esc}[38;5;203m"   # < 30m  red
  elif [ "$rem" -lt 3600 ]; then c_rem="${esc}[38;5;179m"   # < 60m  amber
  else                            c_rem="$c_time"; fi
  if [ "$rh" -gt 0 ]; then rem_fmt="${rh}h ${rm}m"; else rem_fmt="${rm}m"; fi
  remaining_seg="${c_rem}◷ ${rem_fmt} left${reset}"
fi

# ---- account badge (right-aligned) -----------------------------------------
# Claude Code keeps the signed-in account in .claude.json. With CLAUDE_CONFIG_DIR
# set, that file is inside the config dir ($CLAUDE_CONFIG_DIR/.claude.json); for
# the default profile it sits BESIDE the dir, at ~/.claude.json, not inside
# ~/.claude. The script's own dir is tried first, so a copy installed in a
# profile's config dir reads that profile's account even if CLAUDE_CONFIG_DIR
# does not reach the statusline process.
badge=""; badge_text=""; has_acct=""; org_type=""; org_name=""
_cfg_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
for _acct in "$_cfg_dir/.claude.json" "${CLAUDE_CONFIG_DIR:-$HOME}/.claude.json"; do
  [ -f "$_acct" ] || continue
  IFS=$'\037' read -r has_acct org_type org_name < <(
    jq -r '(.oauthAccount // {}) as $a
      | [ (if $a.accountUuid then "1" else "" end),
          ($a.organizationType // ""),
          ($a.organizationName // "") ] | join("\u001f")' "$_acct" 2>/dev/null
  )
  break
done
case "$org_type" in
  claude_enterprise) badge_text="ENTERPRISE"; c_badge="$c_ent" ;;
  claude_team)       badge_text="TEAM";       c_badge="$c_team" ;;
  *)
    # Any other signed-in account is a personal plan: claude_max -> MAX,
    # claude_pro -> PRO. No account at all (API key, Bedrock, Vertex): no badge.
    if [ -n "$has_acct" ]; then
      badge_text="PERSONAL"; c_badge="$c_pers"
      tier="$(printf '%s' "${org_type#claude_}" | tr '[:lower:]' '[:upper:]')"
      [ -n "$tier" ] && badge_text="${badge_text} · ${tier}"
    fi ;;
esac
# Only an organization's name goes on the badge. A personal plan's organization
# is named after the user's email address, which should not be on screen.
case "$org_type" in
  claude_enterprise|claude_team)
    org_short="${org_name%% - Claude}"   # "Acme Corp - Claude" -> "Acme Corp"
    [ -n "$org_short" ] && badge_text="${badge_text} · ${org_short}" ;;
esac
[ -n "$badge_text" ] && badge="${c_badge}${bold}⬢ ${badge_text}${reset}"

# terminal width: the statusline runs with a pipe on stdout, so ask the tty of
# an ancestor process. Falls back to 0, which renders the badge inline.
term_cols() {
  [ -n "$CLAUDE_STATUSLINE_COLS" ] && { printf '%s' "$CLAUDE_STATUSLINE_COLS"; return; }
  local p=$PPID t c
  for _ in 1 2 3; do
    case "$p" in ''|0|1) break ;; esac
    t="$(ps -o tty= -p "$p" 2>/dev/null | tr -d ' ')"
    if [ -n "$t" ] && [ "$t" != "??" ] && [ -e "/dev/$t" ]; then
      c="$(stty size < "/dev/$t" 2>/dev/null | cut -d' ' -f2)"
      [ -n "$c" ] && [ "$c" -gt 0 ] 2>/dev/null && { printf '%s' "$c"; return; }
    fi
    p="$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ')"
    [ -z "$p" ] && break
  done
  printf '0'
}

# visible (ANSI-stripped) character count of a rendered string
vis_len() {
  printf '%b' "$1" | sed $'s/\033\\[[0-9;]*m//g' | LC_ALL=en_US.UTF-8 wc -m | tr -d ' '
}

# ---- render -----------------------------------------------------------------
seg_model="${c_model}${bold}◈ ${model}${reset}"

seg_eff=""
if [ -n "$effort" ]; then
  case "$effort" in
    low)        c_eff="${esc}[38;5;244m" ;;  # grey
    med|medium) c_eff="${esc}[38;5;39m"  ;;  # blue
    high)       c_eff="${esc}[38;5;208m" ;;  # orange
    xhigh|max)  c_eff="${esc}[38;5;170m" ;;  # magenta (hottest)
    *)          c_eff="${esc}[38;5;245m" ;;
  esac
  seg_eff="${c_eff}↑ ${effort}${reset}"
fi

seg_dir="${c_dir}${bold}${folder}${reset}"
[ -n "$branch" ] && seg_dir="${seg_dir} ${c_branch}⎇ ${branch}${dirty}${reset}"

seg_ctx="${c_bar}${bar}${reset} ${c_num}${pct}%${reset} ${dim}·${reset} ${c_num}${used_h}${dim}/${limit_h}${reset}"

seg_cost="${c_cost}\$${cost_fmt}${reset}"

line="${seg_model}"
[ -n "$seg_eff" ] && line="${line}${sep}${seg_eff}"
line="${line}${sep}${seg_dir}${sep}${seg_ctx}${sep}${seg_cost}"
[ -n "$remaining_seg" ] && line="${line}${sep}${remaining_seg}"

if [ -n "$badge" ]; then
  # Claude Code draws the status line 2 columns in from each edge, so it has 4
  # columns fewer than the terminal; a longer line is cut and ends in "…".
  # Fill to exactly that width so the badge ends at the visible edge.
  avail=$(( $(term_cols) - ${CLAUDE_STATUSLINE_MARGIN:-4} ))
  gap=$(( avail - $(vis_len "$line") - $(vis_len "$badge") ))
  if [ "$avail" -gt 0 ] && [ "$gap" -ge 1 ]; then
    line="${line}$(printf '%*s' "$gap" '')${badge}"
  else
    line="${line}${sep}${badge}"
  fi
fi

printf '%b' "$line"
