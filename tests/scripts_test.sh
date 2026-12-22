#!/bin/sh
set -eu

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)/scripts"
NAV="$SCRIPT_DIR/rodeo-nav.sh"
RESIZE="$SCRIPT_DIR/rodeo-resize.sh"

TMPDIR_TEST="$(mktemp -d)"
trap 'rm -rf "$TMPDIR_TEST"' EXIT

LOG="$TMPDIR_TEST/calls.log"
MOCK_BIN_DIR="$TMPDIR_TEST/bin"
mkdir -p "$MOCK_BIN_DIR"
MOCK_RODEO="$MOCK_BIN_DIR/rodeo"

cat > "$MOCK_RODEO" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$MOCK_LOG"
cmd="${1:-} ${2:-}"
case "$cmd" in
  "pane process-info")
    if [ "${MOCK_PROC_FAIL:-0}" = "1" ]; then
      exit 1
    fi
    printf '%s\n' "$MOCK_PROC_JSON"
    ;;
  "pane current")
    printf '%s\n' "$MOCK_CURRENT_JSON"
    ;;
  "pane edges")
    if [ -f "$MOCK_UNZOOM_FLAG" ] && [ -n "${MOCK_EDGES_AFTER_UNZOOM:-}" ]; then
      printf '%s\n' "$MOCK_EDGES_AFTER_UNZOOM"
    else
      printf '%s\n' "$MOCK_EDGES_JSON"
    fi
    ;;
  "pane zoom")
    : > "$MOCK_UNZOOM_FLAG"
    printf '%s\n' '{"ok":true}'
    ;;
  *)
    printf '%s\n' '{"ok":true}'
    ;;
esac
EOF
chmod +x "$MOCK_RODEO"

PASSED=0
FAILED=0

reset_case() {
  : > "$LOG"
  rm -f "$TMPDIR_TEST/unzoomed"
  export MOCK_LOG="$LOG"
  export MOCK_UNZOOM_FLAG="$TMPDIR_TEST/unzoomed"
  export MOCK_PROC_FAIL=0
  export MOCK_PROC_JSON='{"ok":true,"result":{"process_info":{"pane_id":"p1","foreground_processes":[{"pid":1,"name":"zsh","cwd":"/tmp/work"}]}}}'
  export MOCK_CURRENT_JSON='{"ok":true,"result":{"pane":{"pane_id":"p9"}}}'
  export MOCK_EDGES_JSON='{"ok":true,"result":{"edges":{"pane_id":"p1","left":false,"right":false,"up":true,"down":true,"layout":{"zoomed":false,"panes":[]}}}}'
  export MOCK_EDGES_AFTER_UNZOOM=""
  export RODEO_BIN_PATH="$MOCK_RODEO"
  export RODEO_SPLITS_CONFIG="$TMPDIR_TEST/nonexistent.conf"
}

assert_log() {
  _name=$1
  _expected=$2
  _actual=$(cat "$LOG")
  if [ "$_actual" = "$_expected" ]; then
    PASSED=$((PASSED + 1))
  else
    FAILED=$((FAILED + 1))
    printf 'FAIL: %s\n  expected:\n%s\n  actual:\n%s\n' "$_name" "$_expected" "$_actual" >&2
  fi
}

# 1. Foreground nvim forwards default chord without touching edges/zoom.
reset_case
MOCK_PROC_JSON='{"ok":true,"result":{"process_info":{"pane_id":"p7","foreground_processes":[{"pid":2,"name":"nvim","argv":["nvim"],"cwd":"/tmp"}]}}}'
/bin/sh "$NAV" left
assert_log "nav vim forwards ctrl+h" "pane process-info --current
pane send-keys p7 ctrl+h"

# 2. Foreground nvimdiff (case-insensitive) + custom conf key.
reset_case
printf 'nav_key_right=alt+right\nresize_key_left=alt+h\n' > "$TMPDIR_TEST/custom.conf"
export RODEO_SPLITS_CONFIG="$TMPDIR_TEST/custom.conf"
MOCK_PROC_JSON='{"ok": true, "result": {"process_info": {"pane_id": "p8", "foreground_processes": [{"name": "NvimDiff", "cwd": "/tmp"}]}}}'
/bin/sh "$NAV" right
assert_log "nav custom key & pretty json" "pane process-info --current
pane send-keys p8 alt+right"

reset_case
export RODEO_SPLITS_CONFIG="$TMPDIR_TEST/custom.conf"
MOCK_PROC_JSON='{"ok":true,"result":{"process_info":{"pane_id":"p8","foreground_processes":[{"name":"vim"}]}}}'
/bin/sh "$RESIZE" left
assert_log "resize custom key forwards to vim" "pane process-info --current
pane send-keys p8 alt+h"

# 3. False-positive guard: cwd containing "nvim" with shell process must NOT send-keys.
reset_case
MOCK_PROC_JSON='{"ok":true,"result":{"process_info":{"pane_id":"p1","foreground_processes":[{"name":"zsh","cwd":"/Users/dev/nvim-config","cmdline":"cd nvim"}]}}}'
/bin/sh "$NAV" left
assert_log "non-vim with nvim in cwd focuses pane" "pane process-info --current
pane edges --current
pane focus --direction left --current"

# 4. Non-vim resize passes custom amount (default 0.03).
reset_case
/bin/sh "$RESIZE" down 0.05
assert_log "resize non-vim passes amount" "pane process-info --current
pane resize --direction down --amount 0.05 --current"

# 5. Zoomed + unzoom_on_nav=true unzooms and re-reads edges.
reset_case
MOCK_EDGES_JSON='{"ok":true,"result":{"edges":{"pane_id":"p1","left":true,"right":true,"up":true,"down":true,"layout":{"zoomed":true,"panes":[]}}}}'
MOCK_EDGES_AFTER_UNZOOM='{"ok":true,"result":{"edges":{"pane_id":"p1","left":false,"right":true,"up":true,"down":true,"layout":{"zoomed":false,"panes":[]}}}}'
/bin/sh "$NAV" left
assert_log "zoomed unzooms then focuses" "pane process-info --current
pane edges --current
pane zoom --off --current
pane edges --current
pane focus --direction left --current"

# 6. Zoomed + unzoom_on_nav=false skips unzoom and edge check.
reset_case
printf 'unzoom_on_nav=false\n' > "$TMPDIR_TEST/nozoom.conf"
export RODEO_SPLITS_CONFIG="$TMPDIR_TEST/nozoom.conf"
MOCK_EDGES_JSON='{"ok":true,"result":{"edges":{"pane_id":"p1","left":true,"right":true,"up":true,"down":true,"layout":{"zoomed":true,"panes":[]}}}}'
/bin/sh "$NAV" left
assert_log "unzoom_on_nav=false leaves zoom untouched" "pane process-info --current
pane edges --current
pane focus --direction left --current"

# 7. nav_at_edge=stop halts at layout edge.
reset_case
printf 'nav_at_edge=stop\n' > "$TMPDIR_TEST/stop.conf"
export RODEO_SPLITS_CONFIG="$TMPDIR_TEST/stop.conf"
MOCK_EDGES_JSON='{"ok":true,"result":{"edges":{"pane_id":"p1","left":true,"right":false,"up":true,"down":true,"layout":{"zoomed":false,"panes":[]}}}}'
/bin/sh "$NAV" left
assert_log "nav_at_edge=stop halts" "pane process-info --current
pane edges --current"

# 8. 3-pane wrap-around jumps directly to farthest opposite pane (p3 -> p1).
reset_case
MOCK_EDGES_JSON='{
  "ok": true,
  "result": {
    "edges": {
      "pane_id": "p3",
      "left": false,
      "right": true,
      "up": true,
      "down": true,
      "layout": {
        "zoomed": false,
        "panes": [
          {"pane_id": "p1", "focused": false, "rect": {"x": 0, "y": 0, "width": 40, "height": 40}},
          {"pane_id": "p2", "focused": false, "rect": {"x": 40, "y": 0, "width": 40, "height": 40}},
          {"pane_id": "p3", "focused": true, "rect": {"x": 80, "y": 0, "width": 40, "height": 40}}
        ]
      }
    }
  }
}'
/bin/sh "$NAV" right
assert_log "3-pane pretty json wrap p3 -> p1" "pane process-info --current
pane edges --current
pane focus --pane p1"

# 9. process-info missing pane_id falls back to pane current --current.
reset_case
MOCK_PROC_JSON='{"ok":true,"result":{"process_info":{"foreground_processes":[{"name":"nvim"}]}}}'
/bin/sh "$NAV" up
assert_log "fallback pane current when pane_id omitted" "pane process-info --current
pane current --current
pane send-keys p9 ctrl+k"

# 10. process-info failure falls through to non-vim path.
reset_case
MOCK_PROC_FAIL=1
MOCK_EDGES_JSON='{"ok":true,"result":{"edges":{"pane_id":"p1","left":false,"right":false,"up":true,"down":false,"layout":{"zoomed":false,"panes":[]}}}}'
/bin/sh "$NAV" down
assert_log "process-info failure falls through" "pane process-info --current
pane edges --current
pane focus --direction down --current"

# 11. Zero-external-fork proof: PATH contains ONLY mock rodeo dir (no grep/sed/awk/head/tail/tr).
reset_case
MOCK_PROC_JSON='{"ok":true,"result":{"process_info":{"pane_id":"p1","foreground_processes":[{"name":"zsh"}]}}}'
MOCK_EDGES_JSON='{"ok":true,"result":{"edges":{"pane_id":"p1","left":true,"right":false,"up":true,"down":true,"layout":{"zoomed":false,"panes":[{"pane_id":"p1","rect":{"x":0,"y":0,"width":40,"height":40}},{"pane_id":"p2","rect":{"x":40,"y":0,"width":40,"height":40}},{"pane_id":"p3","rect":{"x":80,"y":0,"width":40,"height":40}}]}}}}'
PATH="$MOCK_BIN_DIR" RODEO_BIN_PATH="rodeo" /bin/sh "$NAV" left
assert_log "zero external tools PATH (nav)" "pane process-info --current
pane edges --current
pane focus --pane p3"

reset_case
PATH="$MOCK_BIN_DIR" RODEO_BIN_PATH="rodeo" /bin/sh "$RESIZE" right
assert_log "zero external tools PATH (resize)" "pane process-info --current
pane resize --direction right --amount 0.03 --current"

printf '  scripts_test: passed=%d failed=%d\n' "$PASSED" "$FAILED"
[ "$FAILED" -eq 0 ]
