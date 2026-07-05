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
printf '%b' "$line"
