#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
if [[ -x "$ROOT_DIR/c.sh" ]]; then
  SCRIPT_PATH="$ROOT_DIR/c.sh"
else
  SCRIPT_PATH="$ROOT_DIR/c"
fi
DATA_DIR="$ROOT_DIR/tests/data"

if [[ ! -x "$SCRIPT_PATH" ]]; then
  echo "FAIL: script not executable: $SCRIPT_PATH" >&2
  exit 1
fi

if [[ ! -d "$DATA_DIR" ]]; then
  echo "FAIL: missing data dir: $DATA_DIR" >&2
  exit 1
fi

TMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/c-smoke.XXXXXX")"
cleanup() {
  rm -rf "$TMP_ROOT"
}
trap cleanup EXIT

MOCK_BIN="$TMP_ROOT/bin"
MOCK_PAYLOAD_DIR="$TMP_ROOT/payloads"
MOCK_LOG="$TMP_ROOT/mock.log"
MOCK_COUNT_FILE="$TMP_ROOT/call_count"
STATE_DIR="$TMP_ROOT/state"
mkdir -p "$MOCK_BIN" "$MOCK_PAYLOAD_DIR" "$STATE_DIR" "$TMP_ROOT/other-dir"

cat > "$MOCK_BIN/codex" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

: "${MOCK_COUNT_FILE:?}"
: "${MOCK_PAYLOAD_DIR:?}"
: "${MOCK_LOG:?}"

count=0
[[ -r "$MOCK_COUNT_FILE" ]] && count="$(<"$MOCK_COUNT_FILE")"
count=$(( count + 1 ))
printf '%s\n' "$count" > "$MOCK_COUNT_FILE"

args_file="$MOCK_PAYLOAD_DIR/args.${count}.txt"
payload_file="$MOCK_PAYLOAD_DIR/payload.${count}.txt"
printf '%s\n' "$@" > "$args_file"

if [[ "${1:-}" != "exec" ]]; then
  echo "mock codex: expected first arg to be exec" >&2
  exit 64
fi
shift

mode=exec
thread_id=""
while (( $# )); do
  case "$1" in
    resume) mode=resume; thread_id=$2; shift 2 ;;
    --output-schema|-o|--disable|--sandbox|--web-search|--effort|-m) shift 2 ;;
    --ephemeral|--no-read-memories|--no-subagents|--skip-git-repo-check|--json|--ignore-user-config) shift ;;
    -) cat > "$payload_file"; shift ;;
    *) echo "unexpected argument $1" >&2; exit 65 ;;
  esac
done
[[ -s "$payload_file" ]] || exit 66
case "${MOCK_RESPONSE:-}" in
  stale)
    if [[ $mode == resume ]]; then
      echo '{"type":"turn.failed","error":{"message":"thread not found"}}'
      exit 1
    fi
    echo '{"options":[{"command":"pwd","label":""}]}' >answer ;;
  failure)
    echo '{"type":"item.completed","item":{"type":"agent_message","text":"partial"}}'
    echo '{"type":"turn.failed","error":{"message":"model unavailable"}}'
    exit 3 ;;
  bidi)
    echo '{"options":[{"command":"pwd","label":"x\u202ey"}]}' >answer ;;
  escape)
    echo '{"options":[{"command":"bad\u001b[2J","label":""}]}' >answer ;;
  malformed)
    echo '{"options":[{"command":"echo \"oops","label":"bad"},{"command":"pwd","label":"good"},{"command":"pwd","label":"same"}]}' >answer ;;
  *) printf '{"options":[{"command":"Mock answer %d","label":""}]}\n' "$count" >answer ;;
esac
printf '%s\n' "call=$count mode=$mode thread=$thread_id" >> "$MOCK_LOG"

if [[ "$mode" == "resume" && -n "$thread_id" ]]; then
  tid="$thread_id"
else
  tid="$(printf '11111111-1111-1111-1111-%012d' "$count")"
fi

cat <<JSON
{"type":"thread.started","thread_id":"$tid"}
{"type":"item.completed","item":{"id":"item_$count","type":"agent_message","text":"Mock answer $count"}}
{"type":"turn.completed","usage":{"input_tokens":123,"output_tokens":45}}
JSON
EOF

chmod +x "$MOCK_BIN/codex"

export MOCK_COUNT_FILE MOCK_PAYLOAD_DIR MOCK_LOG

fail() {
  echo "FAIL: $1" >&2
  exit 1
}

assert_contains() {
  local file="$1"
  local text="$2"
  grep -Fq -- "$text" "$file" || fail "expected '$text' in $file"
}

assert_not_contains() {
  local file="$1"
  local text="$2"
  if grep -Fq -- "$text" "$file"; then
    fail "did not expect '$text' in $file"
  fi
}

run_c() {
  PATH="$MOCK_BIN:$PATH" C_STATE_DIR="$STATE_DIR" "$SCRIPT_PATH" "$@"
}

sentinel="$(<"$DATA_DIR/sentinel.txt")"

out1="$(run_c "Suggest a backup strategy")"
[[ "$out1" == "Mock answer 1" ]] || fail "default output should be concise assistant text"
assert_contains "$MOCK_PAYLOAD_DIR/args.1.txt" "--json"
assert_contains "$MOCK_PAYLOAD_DIR/args.1.txt" "--sandbox"
assert_contains "$MOCK_PAYLOAD_DIR/args.1.txt" "read-only"
assert_contains "$MOCK_PAYLOAD_DIR/payload.1.txt" "run commands or inspect files."
assert_contains "$MOCK_PAYLOAD_DIR/payload.1.txt" "Return exactly one option unless explicitly asked"
assert_not_contains "$MOCK_PAYLOAD_DIR/payload.1.txt" "$sentinel"

first_thread="$(jq -r .thread "$STATE_DIR/last.json")"

out2="$(run_c "That was not enough detail, try again")"
[[ "$out2" == "Mock answer 2" ]] || fail "second call should return assistant text"
assert_contains "$MOCK_LOG" "call=2 mode=resume thread=$first_thread"
assert_contains "$MOCK_PAYLOAD_DIR/args.2.txt" "--sandbox"
assert_contains "$MOCK_PAYLOAD_DIR/args.2.txt" "shell_tool"
assert_not_contains "$MOCK_PAYLOAD_DIR/args.2.txt" "--no-subagents"
assert_contains "$MOCK_PAYLOAD_DIR/payload.2.txt" "That was not enough detail, try again"
assert_contains "$MOCK_PAYLOAD_DIR/payload.2.txt" "run commands or inspect files."

out3="$(
  cd "$TMP_ROOT/other-dir" && \
    PATH="$MOCK_BIN:$PATH" C_STATE_DIR="$STATE_DIR" "$SCRIPT_PATH" "Different directory question"
)"
[[ "$out3" == "Mock answer 3" ]] || fail "third call should return assistant text"
assert_contains "$MOCK_LOG" "call=3 mode=exec thread="

verbose_stderr="$TMP_ROOT/v1.stderr"
out4="$(
  cd "$TMP_ROOT/other-dir" && \
    PATH="$MOCK_BIN:$PATH" C_STATE_DIR="$STATE_DIR" "$SCRIPT_PATH" -v "Verbose run check" 2>"$verbose_stderr"
)"
[[ "$out4" == "Mock answer 4" ]] || fail "verbose run should still print assistant text"
assert_contains "$verbose_stderr" "[c] mode=resume"

debug_stderr="$TMP_ROOT/v2.stderr"
out5="$(
  cd "$TMP_ROOT/other-dir" && \
    PATH="$MOCK_BIN:$PATH" C_STATE_DIR="$STATE_DIR" "$SCRIPT_PATH" -vv "Debug run check" 2>"$debug_stderr"
)"
[[ "$out5" == "Mock answer 5" ]] || fail "debug run should still print assistant text"
assert_contains "$debug_stderr" "[c] codex json events:"

printf 'show files\n' | run_c --new -m test-model >/dev/null
assert_contains "$MOCK_LOG" "call=6 mode=exec"
assert_contains "$MOCK_PAYLOAD_DIR/args.6.txt" "test-model"
assert_contains "$MOCK_PAYLOAD_DIR/payload.6.txt" "show files"
assert_not_contains "$MOCK_PAYLOAD_DIR/payload.6.txt" "HOME="
jq '.at=0' "$STATE_DIR/last.json" > "$TMP_ROOT/expired"
mv "$TMP_ROOT/expired" "$STATE_DIR/last.json"
run_c show ls -la >/dev/null
assert_contains "$MOCK_LOG" "call=7 mode=exec"
assert_contains "$MOCK_PAYLOAD_DIR/payload.7.txt" "show ls -la"

saved=$(cat "$STATE_DIR/last.json")
picked=$(MOCK_RESPONSE=malformed C_PREVIOUS="selected" C_PICK=1 C_MODEL=fast-model run_c --new test)
[[ "$picked" == $'pwd\tgood' ]] || fail "invalid or duplicate command reached picker"
assert_contains "$MOCK_PAYLOAD_DIR/args.8.txt" "--ephemeral"
assert_contains "$MOCK_PAYLOAD_DIR/payload.8.txt" "selected"
[[ $(cat "$STATE_DIR/last.json") == "$saved" ]] || fail "picker changed CLI state"
assert_contains "$MOCK_PAYLOAD_DIR/args.8.txt" "fast-model"
assert_contains "$MOCK_PAYLOAD_DIR/payload.8.txt" "give two or three"
C_PICK=1 C_MODEL=fast-model run_c -m override test >/dev/null
assert_contains "$MOCK_PAYLOAD_DIR/args.9.txt" "override"
assert_contains "$MOCK_PAYLOAD_DIR/payload.9.txt" "give two or three"
run_c test >/dev/null
assert_not_contains "$MOCK_PAYLOAD_DIR/payload.10.txt" "give two or three"

saved=$(cat "$STATE_DIR/last.json")
for response in failure escape bidi; do
  if MOCK_RESPONSE=$response run_c test >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"; then
    fail "accepted $response"
  fi
  [[ ! -s "$TMP_ROOT/out" ]] || fail "leaked $response"
  [[ $(cat "$STATE_DIR/last.json") == "$saved" ]] || fail "changed state after failure"
  if [[ $response == failure ]]; then assert_contains "$TMP_ROOT/err" "model unavailable"; fi
done
if printf '  ' | run_c 2>/dev/null; then fail "accepted blank question"; fi

[[ $(MOCK_RESPONSE=stale run_c "where am I" 2>"$TMP_ROOT/err") == pwd ]] || fail "stale thread didn't recover"
assert_contains "$TMP_ROOT/err" "starting fresh"

echo "PASS: smoke tests completed"
