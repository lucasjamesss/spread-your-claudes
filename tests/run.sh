#!/usr/bin/env bash
# Offline tests for spread-your-claudes.
#
# No network and no real provider CLIs: gemini, cursor-agent and codex are
# replaced by stubs on PATH, gemini_webapi by stand-in Python modules, and HOME
# points at a temp dir, so your real config, secrets and ledger are never read
# or written.
#
#   tests/run.sh          exit 0 when every check passes
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/syc-tests.XXXXXX")"
cleanup() { case "$WORK" in */syc-tests.*) rm -rf "$WORK" ;; esac; }
trap cleanup EXIT
WORK="$(cd "$WORK" && pwd)"   # drop the // a trailing slash in TMPDIR leaves

unset XDG_CONFIG_HOME CLAUDE_LANES_DIR CLAUDE_LANES_CONFIG CODEX_HOME PREFIX \
  GEMINI_API_KEY CURSOR_API_KEY GEMINI_WEB_1PSID GEMINI_WEB_1PSIDTS \
  GEMINI_THINK_SECRETS CURSOR_THINK_SECRETS GEMINIWEB_THINK_SECRETS \
  LANE_READONLY LANE_FORCE LANE_COMPARE_LANES PYTHONPATH
export HOME="$WORK/home"
mkdir -p "$HOME" "$WORK/stubs" "$WORK/repo"
export PATH="$HOME/.local/bin:$WORK/stubs:$PATH"
export STUB_LOG="$WORK/stub.log"
: > "$STUB_LOG"

LANES="$HOME/.local/share/claude-lanes"
LEDGER="$LANES/usage.jsonl"
COOL="$LANES/cooldowns"
SECRETS="$HOME/.config/secrets"

PASS=0
FAIL=0
check() {   # check <name> <command...>
  local name="$1"; shift
  if "$@"; then
    PASS=$((PASS + 1)); printf 'ok   %s\n' "$name"
  else
    FAIL=$((FAIL + 1)); printf 'FAIL %s\n' "$name"
  fi
}
has()     { case "$1" in *"$2"*) return 0 ;; *) return 1 ;; esac; }
lacks()   { ! has "$1" "$2"; }
eq()      { [ "$1" = "$2" ]; }
logged()  { grep -qF -- "$1" "$STUB_LOG"; }
last_log() { tail -1 "$STUB_LOG"; }
ledger()  { python3 -c 'import json,sys; print(json.loads(open(sys.argv[1]).read().splitlines()[-1]).get(sys.argv[2]))' "$LEDGER" "$1"; }
mode_of() { python3 -c 'import os,sys; print(oct(os.stat(sys.argv[1]).st_mode & 0o777))' "$1"; }
cool_in() {   # cool_in <lane> <min_secs> <max_secs>: marker is now+min..now+max
  local v now; v="$(cat "$COOL/$1" 2>/dev/null)"; now=$(date +%s)
  case "$v" in ''|*[!0-9]*) return 1 ;; esac
  [ "$v" -ge $((now + $2)) ] && [ "$v" -le $((now + $3)) ]
}
no_cool() { [ ! -s "$COOL/$1" ]; }
files()   { local f; for f in "$@"; do [ -f "$f" ] || return 1; done; }
verdict() { lane-budget --json | python3 -c 'import json,sys; print(json.load(sys.stdin)[sys.argv[1]]["verdict"])' "$1"; }

# --- stub provider CLIs ------------------------------------------------------
# Each stub appends one line to $STUB_LOG: name|cwd=...|arg|arg|... (newlines in
# args become spaces), written in one go so parallel lanes do not interleave,
# then answers according to STUB_OUT / STUB_JSON / STUB_EXIT.
cat > "$WORK/stubs/gemini" <<'EOF'
#!/usr/bin/env bash
line="$({ printf 'gemini|cwd=%s|' "$PWD"; printf '%s|' "$@"; } | tr '\n' ' ')"
printf '%s\n' "$line" >> "$STUB_LOG"
echo "Loaded cached credentials."
printf '%s\n' "${STUB_OUT:-stub gemini answer}"
exit "${STUB_EXIT:-0}"
EOF
cat > "$WORK/stubs/cursor-agent" <<'EOF'
#!/usr/bin/env bash
line="$({ printf 'cursor-agent|cwd=%s|' "$PWD"; printf '%s|' "$@"; } | tr '\n' ' ')"
printf '%s\n' "$line" >> "$STUB_LOG"
if [ -n "${STUB_JSON:-}" ]; then
  printf '%s\n' "$STUB_JSON"
else
  printf '{"type":"result","subtype":"success","is_error":false,"result":"%s","usage":{"inputTokens":11,"outputTokens":7}}\n' "${STUB_OUT:-stub cursor answer}"
fi
exit "${STUB_EXIT:-0}"
EOF
cat > "$WORK/stubs/codex" <<'EOF'
#!/usr/bin/env bash
line="$({ printf 'codex|cwd=%s|' "$PWD"; printf '%s|' "$@"; } | tr '\n' ' ')"
printf '%s\n' "$line" >> "$STUB_LOG"
out=""; prev=""
for a in "$@"; do [ "$prev" = "--output-last-message" ] && out="$a"; prev="$a"; done
echo "exec: cat notes.txt  (the notes mention HTTP 429 and rate limit handling)"
[ -n "${STUB_ERR:-}" ] && printf '%s\n' "$STUB_ERR"
echo "tokens used"
echo "12,345"
echo "transcript copy of the answer"
[ -n "$out" ] && [ "${STUB_EXIT:-0}" = 0 ] && printf '%s\n' "${STUB_OUT:-stub codex answer}" > "$out"
exit "${STUB_EXIT:-0}"
EOF
chmod +x "$WORK/stubs/gemini" "$WORK/stubs/cursor-agent" "$WORK/stubs/codex"

echo "== install"
out="$("$REPO/install.sh" 2>&1)"; rc=$?
check "install.sh exits 0" eq "$rc" 0
n=0
for w in codex-think cursor-think gemini-think geminiweb-think lane-budget lane-compare lane-cool lane-doctor lane-guard; do
  [ -x "$HOME/.local/bin/$w" ] && n=$((n + 1))
done
check "install.sh puts all 9 commands on PATH" eq "$n" 9
check "install.sh copies the budget engine" files "$LANES/budget.py" "$LANES/lib.sh" "$LANES/record.py"
check "install.sh creates budgets.json" test -f "$HOME/.config/claude-lanes/budgets.json"
check "secret templates are mode 600" eq "$(mode_of "$SECRETS/gemini.env")" 0o600
out="$("$REPO/install.sh" 2>&1)"
check "re-running install.sh keeps existing config" has "$out" "kept    $HOME/.config/claude-lanes/budgets.json"

echo "== lane-doctor"
out="$(lane-doctor 2>&1)"
check "lane-doctor flags the missing Gemini key" has "$out" "gemini-think: needs setup"
check "lane-doctor flags Codex without auth.json" has "$out" "codex-think: CLI found, no auth.json"
printf 'GEMINI_API_KEY=test-key-not-real\n' > "$SECRETS/gemini.env"
out="$(lane-doctor 2>&1)"; rc=$?
check "lane-doctor sees the Gemini key" has "$out" "gemini-think: READY"
check "lane-doctor exits 0 when a lane is ready" eq "$rc" 0
check "lane-doctor never prints the key" lacks "$out" "test-key-not-real"

echo "== lane-budget"
out="$(lane-budget 2>&1)"
check "empty ledger is reported" has "$out" "ledger empty"
check "an unused lane is GREEN" eq "$(verdict gemini)" GREEN
out="$(lane-budget --since abc 2>&1)"; rc=$?
check "--since rejects a non-number" eq "$rc" 1
check "--since error has no traceback" lacks "$out" "Traceback"

echo "== gemini-think"
out="$(gemini-think -h)"; rc=$?
check "-h prints usage and exits 0" has "$out" "usage: gemini-think"
check "-h does not call the backend" eq "$(wc -l < "$STUB_LOG" | tr -d ' ')" 0
gemini-think -x "q" >/dev/null 2>&1; rc=$?
check "unknown flag exits 1" eq "$rc" 1
gemini-think -C "$WORK/missing" "q" >/dev/null 2>&1; rc=$?
check "missing -C directory exits 1" eq "$rc" 1
out="$(cd "$WORK" && STUB_OUT="see src/auth.ts:429 for the rate limit check" gemini-think -C repo what calls foo)"; rc=$?
check "success exits 0" eq "$rc" 0
check "answer is printed without CLI noise" eq "$out" "see src/auth.ts:429 for the rate limit check"
check "unquoted words reach the backend as one task" has "$(last_log)" "Task: what calls foo|"
check "relative -C runs the CLI in that directory" has "$(last_log)" "cwd=$WORK/repo|"
check "default mode auto-approves (yolo)" has "$(last_log)" "|--approval-mode|yolo|"
check "an answer that mentions 429 sets no cooldown" no_cool gemini
check "the call is in the ledger" eq "$(ledger lane)/$(ledger status)" "gemini/0"
LANE_READONLY=1 gemini-think "q" >/dev/null
check "LANE_READONLY=1 uses --approval-mode plan" has "$(last_log)" "|--approval-mode|plan|"
check "read-only prompt drops the edit permission" lacks "$(last_log)" "You may read, edit"
check "read-only prompt says so" has "$(last_log)" "READ-ONLY call"
LANE_READONLY=0 gemini-think "q" >/dev/null
check "LANE_READONLY=0 means off" has "$(last_log)" "|--approval-mode|yolo|"
out="$(STUB_EXIT=1 STUB_OUT='[API Error: {"error":{"code":429,"status":"RESOURCE_EXHAUSTED"}}] Please retry in 38.2s.' gemini-think "q" 2>&1)"; rc=$?
check "a failed call exits non-zero" eq "$rc" 1
check "a rate-limited failure writes a cooldown from 'retry in'" cool_in gemini 30 60
check "the failed call is in the ledger" eq "$(ledger status)" 1

echo "== lane-guard / lane-cool"
check "a cooling lane is RED" eq "$(verdict gemini)" RED
lane-guard gemini 2>/dev/null; rc=$?
check "lane-guard refuses a RED lane (exit 3)" eq "$rc" 3
n_before="$(wc -l < "$STUB_LOG")"
gemini-think "q" >/dev/null 2>&1; rc=$?
check "gemini-think stops at the guard" eq "$rc" 3
check "a refused call does not reach the backend" eq "$(wc -l < "$STUB_LOG")" "$n_before"
LANE_FORCE=1 lane-guard gemini 2>/dev/null; rc=$?
check "LANE_FORCE=1 overrides the guard" eq "$rc" 0
out="$(lane-cool gemini clear)"
check "lane-cool clear lifts the cooldown" eq "$(verdict gemini)" GREEN
out="$(lane-cool cursor 5)"
check "lane-cool parks a lane with a readable date" has "$out" "parked RED for 5m (until 2"
check "lane-cool lists the cooldown" has "$(lane-cool)" "cursor    cooling"
check "a parked lane is RED" eq "$(verdict cursor)" RED
lane-cool cursor clear >/dev/null
lane-cool cursor soon >/dev/null 2>&1; rc=$?
check "lane-cool rejects non-numeric minutes" eq "$rc" 1
lane-cool nosuchlane 5 >/dev/null 2>&1; rc=$?
check "lane-cool rejects an unknown lane" eq "$rc" 1

echo "== cursor-think"
out="$(cd "$WORK" && cursor-think -C repo "q")"; rc=$?
check "success exits 0" eq "$rc" 0
check "result text is printed" eq "$out" "stub cursor answer"
check "relative -C becomes an absolute --workspace" has "$(last_log)" "|--workspace|$WORK/repo|"
check "default mode passes --force" has "$(last_log)" "|--force|"
check "token counts are recorded" eq "$(ledger tokens_in)/$(ledger tokens_out)" "11/7"
LANE_READONLY=1 cursor-think "q" >/dev/null
check "LANE_READONLY=1 uses --mode plan" has "$(last_log)" "|--mode|plan|"
check "LANE_READONLY=1 drops --force" lacks "$(last_log)" "|--force|"
out="$(STUB_JSON='{"type":"result","subtype":"error","is_error":true,"result":"You have hit your usage limit"}' cursor-think "q" 2>&1)"; rc=$?
check "an error result exits 1 even when the CLI exits 0" eq "$rc" 1
check "the error result is recorded as a failure" eq "$(ledger status)" 1
check "a usage-limit error writes the default cooldown" cool_in cursor 800 1000
lane-cool cursor clear >/dev/null

echo "== codex-think"
out="$(codex-think -C "$WORK/repo" "q")"; rc=$?
check "success exits 0" eq "$rc" 0
check "the answer comes from --output-last-message" eq "$out" "stub codex answer"
check "network stays off" has "$(last_log)" "|-c|sandbox_workspace_write.network_access=false|"
check "default sandbox is workspace-write" has "$(last_log)" "|-s|workspace-write|"
check "a transcript that mentions 429 sets no cooldown" no_cool codex
check "the token count is parsed from the next line" eq "$(ledger tokens_out)" 12345
lane-guard codex 2>/dev/null; rc=$?
check "min_spacing_secs makes the next codex call RED" eq "$rc" 3
export LANE_FORCE=1   # the rest of the codex calls would hit min spacing
LANE_READONLY=1 codex-think "q" >/dev/null 2>&1
check "LANE_READONLY=1 uses the read-only sandbox" has "$(last_log)" "|-s|read-only|"
codex-think -e ultra "q" >/dev/null 2>&1
check "-e ultra sets model_reasoning_effort" has "$(last_log)" '|-c|model_reasoning_effort="ultra"|'
out="$(STUB_EXIT=1 STUB_ERR="ERROR: You've hit your usage limit. Try again at 11:59 PM." codex-think "q" 2>&1)"; rc=$?
check "a failed codex call exits non-zero" eq "$rc" 1
check "'try again at' sets a cooldown later today or tomorrow" cool_in codex 0 86400
unset LANE_FORCE
lane-cool codex clear >/dev/null

echo "== geminiweb-think (stand-in gemini_webapi)"
mkdir -p "$WORK/gw/new/gemini_webapi" "$WORK/gw/old/gemini_webapi"
cat > "$WORK/gw/new/gemini_webapi/__init__.py" <<'EOF'
# Newer API shape: models resolved per account, client.deep_research(),
# no extended_thinking keyword (unknown keywords raise).
def set_log_level(level):
    pass
class _R:
    def __init__(self, text, done=True):
        self.text, self.done = text, done
class GeminiClient:
    def __init__(self, psid, psidts=None):
        self.cookies = {"__Secure-1PSIDTS": "rotated-test-value"}
    async def init(self, timeout=30, auto_refresh=True):
        pass
    def resolve_model(self, name):
        return name
    async def generate_content(self, prompt, files=None, model=None, gem=None, chat=None, **kwargs):
        if kwargs:
            raise TypeError("unexpected keyword arguments %r" % sorted(kwargs))
        return _R("new-api model=%s" % model)
    async def deep_research(self, prompt, poll_interval=10.0, timeout=600.0):
        return _R("new-api deep report")
    async def close(self):
        pass
EOF
cat > "$WORK/gw/old/gemini_webapi/__init__.py" <<'EOF'
# Older API shape: Model enum, deep_research / extended_thinking keywords.
def set_log_level(level):
    pass
class _R:
    def __init__(self, text):
        self.text = text
class GeminiClient:
    def __init__(self, psid, psidts=None):
        self.cookies = {}
    async def init(self, timeout=30, auto_refresh=True):
        pass
    async def generate_content(self, prompt, model=None, deep_research=False, extended_thinking=False):
        return _R("old-api model=%s deep=%s think=%s" % (getattr(model, "model_name", model), deep_research, extended_thinking))
    async def close(self):
        pass
EOF
cat > "$WORK/gw/old/gemini_webapi/constants.py" <<'EOF'
from enum import Enum
class Model(Enum):
    UNSPECIFIED = "unspecified"
    FLASH = "gemini-flash"
    PRO = "gemini-pro"
    PRO_ADVANCED = "gemini-pro-advanced"
    @property
    def model_name(self):
        return self.value
EOF
out="$(geminiweb-think "q" 2>&1)"; rc=$?
check "no cookies: exits 1 with a pointer to the docs" eq "$rc/$(has "$out" "docs/COOKIES.md" && echo y)" "1/y"
printf 'GEMINI_WEB_1PSID=test-psid\nGEMINI_WEB_1PSIDTS=test-psidts\n' > "$SECRETS/gemini-web.env"
out="$(PYTHONPATH="$WORK/gw/new" geminiweb-think "q" 2>&1)"
check "new API: default model is gemini-pro" eq "$out" "new-api model=gemini-pro"
out="$(PYTHONPATH="$WORK/gw/new" geminiweb-think -e high "q" 2>&1)"
check "new API: -e high sends gemini-pro, no unknown keywords" eq "$out" "new-api model=gemini-pro"
out="$(PYTHONPATH="$WORK/gw/new" geminiweb-think --deep "q" 2>&1)"
check "new API: --deep uses client.deep_research" eq "$out" "new-api deep report"
check "a rotated 1PSIDTS is written back" grep -qx 'GEMINI_WEB_1PSIDTS=rotated-test-value' "$SECRETS/gemini-web.env"
out="$(PYTHONPATH="$WORK/gw/old" geminiweb-think -e high "q" 2>&1)"
check "old API: -e high uses the enum and extended thinking" eq "$out" "old-api model=gemini-pro-advanced deep=False think=True"
out="$(PYTHONPATH="$WORK/gw/old" geminiweb-think --deep "q" 2>&1)"
check "old API: --deep uses the keyword" eq "$out" "old-api model=gemini-pro deep=True think=False"

echo "== lane-compare"
n_before="$(wc -l < "$STUB_LOG")"
lane-compare --lanes gemini,cursr "q" >/dev/null 2>&1; rc=$?
check "an unknown lane exits 1" eq "$rc" 1
check "an unknown lane starts nothing" eq "$(wc -l < "$STUB_LOG")" "$n_before"
out="$(LANE_FORCE=1 lane-compare --json --lanes gemini,cursor,codex -C "$WORK/repo" "q" 2>/dev/null)"; rc=$?
check "all three stub lanes succeed" eq "$rc" 0
check "the JSON report counts them" eq "$(printf '%s' "$out" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d["ok"], d["fail"])')" "3 0"
check "lane-compare runs gemini read-only" has "$(grep '^gemini|' "$STUB_LOG" | tail -1)" "|--approval-mode|plan|"
check "lane-compare runs cursor read-only" has "$(grep '^cursor-agent' "$STUB_LOG" | tail -1)" "|--mode|plan|"
check "lane-compare runs codex read-only" has "$(grep '^codex' "$STUB_LOG" | tail -1)" "|-s|read-only|"
out="$(LANE_FORCE=1 lane-compare --lanes gemini,cursor "q" 2>/dev/null)"
check "the text report ends with the summary line" has "$out" "DONE: 2/2 lanes OK"

echo "== lib.sh rate-limit parsing"
scan() {   # scan <lane> <text>: run lane_scan_ratelimit from the installed lib.sh
  printf '%s\n' "$2" > "$WORK/scan.in"
  (
    # shellcheck source=/dev/null
    . "$LANES/lib.sh"
    lane_scan_ratelimit "$1" < "$WORK/scan.in"
  )
}
scan unit "see src/auth.ts:429"; rc=$?
check "a bare :429 line number is not a rate limit" eq "$rc/$(no_cool unit && echo none)" "1/none"
scan unit "Quota exceeded for quota metric"
check "'quota exceeded' sets the 15-minute default" cool_in unit 890 910
scan unit "try again at 23:59"
check "24-hour 'try again at' is parsed" cool_in unit 0 86400

echo "== XDG_CONFIG_HOME"
out="$(HOME="$WORK/home2" XDG_CONFIG_HOME="$WORK/xdg" "$REPO/install.sh" 2>&1)"
check "install.sh writes budgets.json under XDG_CONFIG_HOME" test -f "$WORK/xdg/claude-lanes/budgets.json"
HOME="$WORK/home2" XDG_CONFIG_HOME="$WORK/xdg" lane-budget >/dev/null 2>&1; rc=$?
check "lane-budget finds it there" eq "$rc" 0

echo "== uninstall"
out="$("$REPO/uninstall.sh" --purge 2>&1)"; rc=$?
check "uninstall.sh exits 0" eq "$rc" 0
check "uninstall.sh removes the commands" test ! -e "$HOME/.local/bin/gemini-think"
check "--purge removes the config" test ! -e "$HOME/.config/claude-lanes"
check "secrets are left alone" test -f "$SECRETS/gemini.env"

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
