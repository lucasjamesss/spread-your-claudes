#!/usr/bin/env bash
# Shared helpers for the lane wrappers (codex-think / gemini-think /
# cursor-think / geminiweb-think). Sourced, not executed. Records every lane
# call to a local ledger and writes a cooldown marker when a failed call shows
# a rate or quota limit. There is no usage API for any of these backends --
# this is all local bookkeeping so `lane-budget` can give a spend picture.

LANES_DIR="${CLAUDE_LANES_DIR:-$HOME/.local/share/claude-lanes}"
LANES_LEDGER="$LANES_DIR/usage.jsonl"
LANES_COOLDOWNS="$LANES_DIR/cooldowns"
mkdir -p "$LANES_COOLDOWNS" 2>/dev/null || true

# lane_scan_ratelimit <lane> <<< "$RAW"
# Feed it the output of a FAILED call only: a successful answer can mention
# "429" or "rate limit" as plain content. If the output signals a rate/quota
# limit, write a cooldown marker ("$LANES_COOLDOWNS/<lane>" = epoch seconds
# until which the lane is RED) and return 0; otherwise return 1.
lane_scan_ratelimit() {
  local lane="$1" raw now until="" secs="" hhmm t
  raw="$(cat)"
  now=$(date +%s)

  # "Please retry in 38.371s" / "try again in 42 seconds"
  secs="$(printf '%s\n' "$raw" | grep -oiE 'retry in [0-9]+' | grep -oE '[0-9]+' | head -1)"
  [ -z "$secs" ] && secs="$(printf '%s\n' "$raw" | grep -oiE 'try again in [0-9]+ ?s' | grep -oE '[0-9]+' | head -1)"

  # "try again at 2:54 PM" / "try again at 14:54" -> today at that local time
  # (tomorrow if already past)
  hhmm="$(printf '%s\n' "$raw" | grep -oiE 'try again at [0-9]{1,2}:[0-9]{2} ?(AM|PM)?' | grep -oiE '[0-9]{1,2}:[0-9]{2} ?(AM|PM)?' | head -1)"

  if [ -n "$secs" ]; then
    until=$(( now + secs ))
  elif [ -n "$hhmm" ]; then
    t="$(printf '%s' "$hhmm" | tr '[:lower:]' '[:upper:]' | sed 's/\([0-9]\)\([AP]M\)/\1 \2/')"
    case "$t" in
      *M) until="$(date -j -f '%I:%M %p' "$t" +%s 2>/dev/null || date -d "$t" +%s 2>/dev/null || true)" ;;
      *)  until="$(date -j -f '%H:%M' "$t" +%s 2>/dev/null || date -d "$t" +%s 2>/dev/null || true)" ;;
    esac
    case "$until" in
      ''|*[!0-9]*) until=$(( now + 900 )) ;;   # could not parse the time
      *) [ "$until" -lt "$now" ] && until=$(( until + 86400 )) ;;
    esac
  elif printf '%s\n' "$raw" | grep -qiE 'quota exceeded|exceeded your current quota|usage limit|rate limit|rate-limit|RESOURCE_EXHAUSTED|too many requests|(status|code|http|error)[^0-9a-z]{0,3}429'; then
    until=$(( now + 900 ))   # unknown duration -> 15 min default backoff
  fi

  if [ -n "$until" ]; then
    printf '%s\n' "$until" > "$LANES_COOLDOWNS/$lane"
    return 0
  fi
  return 1
}

# lane_record <lane> <model> <effort> <status> <dur_s> <tok_in> <tok_out>
# Appends one JSON line to the ledger. Empty numeric fields become null.
lane_record() {
  local lane="$1" model="$2" effort="${3:-}" status="${4:-}" dur="${5:-}" tin="${6:-}" tout="${7:-}"
  local rl=false cd_until
  cd_until="$(cat "$LANES_COOLDOWNS/$lane" 2>/dev/null || true)"
  case "$cd_until" in
    ''|*[!0-9]*) : ;;
    *) [ "$cd_until" -gt "$(date +%s)" ] && rl=true ;;
  esac
  local ts; ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  local rp="${CLAUDE_LANES_DIR:-$HOME/.local/share/claude-lanes}/record.py"
  if [ -f "$rp" ]; then
    python3 "$rp" "$lane" "$model" "$effort" "$status" "$dur" "$tin" "$tout" "$ts" "$rl" "$LANES_LEDGER" 2>/dev/null \
      || printf '{"ts":"%s","lane":"%s","model":"%s","status":"%s"}\n' "$ts" "$lane" "$model" "$status" >> "$LANES_LEDGER"
  else
    printf '{"ts":"%s","lane":"%s","model":"%s","status":"%s"}\n' "$ts" "$lane" "$model" "$status" >> "$LANES_LEDGER"
  fi
}
