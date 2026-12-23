#!/usr/bin/env bash
# Sourcing from zsh installs the command and Enter widget in this shell only.
if [[ -n ${ZSH_VERSION:-} && ${ZSH_EVAL_CONTEXT:-} == *:file ]]; then
  typeset -g _c_path=${${(%):-%x}:A}
  function c { bash "$_c_path" "$@"; }
  source <(c --zsh)
  return
fi
# Do not let sourcing in Bash change the caller's options or consume its stdin.
if [[ -n ${BASH_VERSION:-} && ${BASH_SOURCE[0]} != "$0" ]]; then
  _c_path="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/$(basename "${BASH_SOURCE[0]}")"
  function c { bash "$_c_path" "$@"; }
  return
fi
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: c [options] [--] <question...>
       echo "question" | c
       source <(c --zsh)

  --new                          Start fresh instead of following up
  --zsh                          Print zsh bindings for # questions
  -w, --window SECONDS           Resume window in this directory (300)
  -m, --model MODEL              Override the Codex default
  -r, --reasoning-effort LEVEL   Set reasoning effort (low)
  -v, --verbose                  Show request details on stderr
  -vv                            Include Codex stderr and JSON events
  -h, --help                     Show this help

C_MODEL sets the model unless -m is given.
C_STATE_DIR overrides the CLI state directory.
C_CONTEXT_ENV_VARS names extra environment variables to share, separated by spaces.
EOF
}

zsh_widget() {
  cat <<'EOF'
# One accepted suggestion and its alternatives, local to this shell.
typeset -ga _c_rows
typeset -g _c_dir _c_question _c_selected _c_time

_c_fetch() {
  emulate -L zsh
  zmodload zsh/zselect || return 1
  local fd row frames='⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏'
  local -i tick=0
  local -F 1 SECONDS=0
  # Separate diagnostics from command rows before sending them to ZLE.
  exec {fd}< <(C_PICK=1 C_PREVIOUS="$2" c -- "$1" </dev/null 2> >(LC_ALL=C tr -d '\000-\011\013-\037\177'))
  {
    until zselect -t 9 "$fd"; do
      POSTDISPLAY="  ${frames[1+tick%10]}  ${SECONDS}s"
      (( tick < 40 )) || POSTDISPLAY+='  · Ctrl-C to cancel'
      (( ++tick ))
      zle -R
    done
    while IFS= read -ru "$fd" row; do
      if [[ $row != *$'\t'* ]]; then
        zle -M "${row[1,200]}"
        return 1
      fi
      rows+=("$row")
    done
    (( ${#rows} > 0 && ${#rows} <= 3 ))
  } always {
    exec {fd}<&-
    POSTDISPLAY=''
  }
}

_c_choose() {
  emulate -L zsh
  local key prefix mark row cmd label pad
  local -i i width=0
  for row in "${rows[@]}"; do
    cmd=${row%%$'\t'*}
    (( ${#cmd} > width )) && width=${#cmd}
  done
  {
    while true; do
      POSTDISPLAY=''
      for (( i=1; i<=${#rows}; ++i )); do
        row=$rows[i]
        mark=' '
        (( i == pick )) && mark='›'
        cmd=${row%%$'\t'*}
        label=${row#*$'\t'}
        POSTDISPLAY+=$'\n'"$mark $i  $cmd"
        if [[ -n $label ]]; then
          if (( width + ${#label} + 9 < COLUMNS )); then
            printf -v pad '%*s' "$((width - ${#cmd}))" ''
            POSTDISPLAY+="$pad  · $label"
          else
            POSTDISPLAY+=$'\n'"     · $label"
          fi
        fi
      done
      if (( COLUMNS >= 50 )); then
        POSTDISPLAY+=$'\n  ↑↓ move   Enter or number to edit   Esc cancel'
      else
        POSTDISPLAY+=$'\n  ↑↓  Enter edit  Esc cancel'
      fi
      zle -R
      read -rk 1 key || return 1
      if [[ $key == $'\e' ]]; then
        read -rt 0.1 -k 1 prefix || return 1
        [[ $prefix == '[' || $prefix == O ]] || return 1
        read -rt 0.1 -k 1 key || return 1
      fi
      case $key in
        [123]) (( key <= ${#rows} )) && { pick=$key; return 0; } ;;
        A|k) pick=$(( (pick + ${#rows} - 2) % ${#rows} + 1 )) ;;
        B|j|$'\t') pick=$(( pick % ${#rows} + 1 )) ;;
        $'\r'|$'\n') return 0 ;;
        q) return 1 ;;
      esac
    done
  } always {
    POSTDISPLAY=''
  }
}

_c_suggest() {
  emulate -L zsh
  if [[ $CONTEXT != start || $BUFFER != '#'* || $BUFFER == *$'\n'* ||
        $BUFFER == '#!'* || $BUFFER == '##'* ]]; then
    zle _c_original_accept_line "$@"
    return
  fi

  zmodload zsh/datetime
  local question=${BUFFER#\#} previous=''
  local -a rows
  local -i pick=1
  question=${question#"${question%%[![:space:]]*}"}
  if [[ $question == /new || $question == '/new '* ]]; then
    _c_rows=() _c_dir='' _c_selected='' _c_question=''
    question=${question#/new}
    question=${question# }
    if [[ -z $question ]]; then
      BUFFER=''
      zle -M 'c: cleared'
      return
    fi
  fi

  if [[ $_c_dir == "$PWD" ]] && (( EPOCHSECONDS >= _c_time && EPOCHSECONDS - _c_time < 300 )); then
    if [[ -z $question || $question == "$_c_question" ]]; then
      rows=("${_c_rows[@]}")
      local -i i
      for (( i=1; i<=${#rows}; ++i )); do
        [[ ${rows[i]%%$'\t'*} == "$_c_selected" ]] && pick=$i
      done
      question=$_c_question
    elif [[ -n $_c_selected ]]; then
      previous="$_c_question → $_c_selected"
    fi
  fi
  if [[ -z $question ]]; then
    zle -M 'Type a question after # and press Enter'
    return
  fi
  if (( ! ${#rows} )); then
    _c_fetch "$question" "$previous" || return 0
    _c_rows=("${rows[@]}")
    _c_dir=$PWD _c_time=$EPOCHSECONDS _c_question=$question _c_selected=''
  fi
  if (( ${#rows} > 1 )); then
    _c_choose || return 0
  fi
  # Let already queued keys act on the question, never on a new command.
  (( PENDING || KEYS_QUEUED_COUNT )) && return 0
  BUFFER=${rows[pick]%%$'\t'*}
  CURSOR=${#BUFFER}
  _c_selected=$BUFFER
}
if [[ ${widgets[accept-line]} != user:_c_suggest ]]; then
  zle -A accept-line _c_original_accept_line
  zle -N accept-line _c_suggest
fi
EOF
}

die() { printf 'c: %s\n' "$1" >&2; exit "${2:-1}"; }
note() { if (( verbose )); then printf '[c] %s\n' "$*" >&2; fi; }

new=0 verbose=0 model="${C_MODEL:-}" window=300 effort=low picker=${C_PICK:-0}
while (( $# )); do
  case "$1" in
    --new) new=1 ;;
    --zsh) zsh_widget; exit 0 ;;
    -v|--verbose) (( verbose += 1 )) ;;
    -vv) verbose=2 ;;
    -h|--help) usage; exit 0 ;;
    -m|--model|-w|--window|-r|--reasoning-effort)
      [[ -n ${2:-} ]] || die "missing value for $1" 2
      case "$1" in
        -m|--model) model=$2 ;;
        -w|--window) window=$2 ;;
        -r|--reasoning-effort) effort=$2 ;;
      esac
      shift ;;
    --) shift; break ;;
    -*) die "unknown option: $1" 2 ;;
    *) break ;;
  esac
  shift
done
[[ $window =~ ^[1-9][0-9]*$ ]] || die "window must be a positive integer" 2
if (( $# )); then
  question="$*"
elif [[ ! -t 0 ]]; then
  question=$(cat)
else
  usage >&2
  exit 1
fi
[[ $question =~ [^[:space:]] ]] || die "empty question" 2
for dep in codex jq; do
  command -v "$dep" >/dev/null || die "$dep not found in PATH" 127
done

# The CLI can resume an actual thread. The widget never writes conversation state.
umask 077
thread=''
if [[ $picker != 1 ]]; then
  dir="${C_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/c}"
  mkdir -p "$dir"
  dir=$(cd "$dir" && pwd -P)
  if (( !new )) && [[ -r $dir/last.json ]]; then
    thread=$(jq -er --arg cwd "$PWD" --argjson window "$window" '
      select(.cwd == $cwd and .at <= now and now - .at < $window)
      | .thread | strings | select(test("^[a-zA-Z0-9][a-zA-Z0-9_-]*$"))
    ' "$dir/last.json" 2>/dev/null || true)
  fi
fi

tmp=$(mktemp -d "${TMPDIR:-/tmp}/c.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
cat >"$tmp/schema" <<'JSON'
{"type":"object","additionalProperties":false,"required":["options"],"properties":{
  "options":{"type":"array","minItems":1,"maxItems":3,"items":{
    "type":"object","additionalProperties":false,"required":["command","label"],
    "properties":{"command":{"type":"string"},"label":{"type":"string"}}
  }}
}}
JSON

prompt() {
  local name tool shell="${SHELL:-sh}"
  local -a names
  [[ $picker != 1 ]] || shell=zsh
  cat <<'EOF'
Translate the request into the simplest correct shell command. Never use tools,
run commands or inspect files. Do not assume anything about the current folder.
Each option is a complete, independent, single-line command. No Markdown, comments,
placeholders or explanations. Quote literal arguments for the target shell.
Prefer built-ins and native tools. Check platform flags. Avoid sudo. Preview destructive changes.
Use an empty label for one answer. For alternatives, put the best first and label
each with its distinguishing tradeoff in 2-4 words. Never split steps into options.
EOF
  if [[ $picker == 1 ]]; then
    cat <<'EOF'
Default to one. If the request has different likely meanings (e.g. disk usage:
volume space vs folder size), real tradeoffs, or asks for alternatives, give two or three.
Label each outcome. Avoid cosmetic variants.
EOF
    if [[ -n ${C_PREVIOUS:-} ]]; then
      printf 'Only for a follow-up, previous request and selection: %s\n' "$C_PREVIOUS"
    fi
  else
    printf '%s\n' 'Return exactly one option unless explicitly asked for alternatives.'
  fi
  printf 'Target: %s %s. Optional tools on PATH:' "$(uname -s)" "${shell##*/}"
  for tool in rg fd jq git gfind gsed; do
    if command -v "$tool" >/dev/null; then printf ' %s' "$tool"; fi
  done
  printf '\n'
  read -r -a names <<< "${C_CONTEXT_ENV_VARS:-}"
  for name in "${names[@]:-}"; do
    [[ $name =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || continue
    [[ -n ${!name:-} ]] && printf '%s=%q\n' "$name" "${!name}"
  done
  printf 'Request: %s\n' "$question"
}
prompt >"$tmp/request"

run() {
  local -a cmd
  cmd=(codex exec --sandbox read-only --ignore-user-config --skip-git-repo-check
       --disable shell_tool --disable unified_exec --disable shell_snapshot
       --disable apps --disable plugins --disable hooks --web-search disabled
       --json --effort "$effort" --output-schema schema -o answer)
  [[ -z $model ]] || cmd+=(-m "$model")
  if [[ -n $thread ]]; then
    note "mode=resume thread=$thread"
    cmd+=(resume "$thread")
  else
    note "mode=new model=${model:-default} effort=$effort"
    cmd+=(--no-read-memories --no-subagents)
    [[ $picker != 1 ]] || cmd+=(--ephemeral)
  fi
  : > "$tmp/answer"
  (cd "$tmp" && exec "${cmd[@]}" - <request >events 2>errors)
}

# A failed turn must never surface a partial suggestion.
request() {
  rc=0
  run || rc=$?
  if (( verbose >= 2 )); then
    note 'codex json events:'
    cat "$tmp/events" "$tmp/errors" >&2
  fi
  error=$(jq -Rrs '[split("\n")[] | fromjson? | objects | select(.type=="turn.failed")
    | .error.message // "turn failed"] | last // empty' "$tmp/events")
  if (( rc )) && [[ -z $error ]]; then error=$(tail -1 "$tmp/errors"); fi
}
request
# A deleted Codex session can leave a valid-looking ID in the CLI state.
missing_thread='(thread|session|rollout).*(not[[:space:]]found|does[[:space:]]not[[:space:]]exist)|no[[:space:]]rollout[[:space:]]found'
if [[ -n $thread && $error =~ $missing_thread ]]; then
  printf '%s\n' 'c: previous session unavailable, starting fresh' >&2
  thread=''
  request
fi
if (( rc )) || [[ -n $error ]]; then
  (( rc )) || rc=1
  die "${error:-request failed (use -vv for details)}" "$rc"
fi

# The schema guides generation. Enforce the terminal boundary independently.
[[ -s $tmp/answer ]] && jq -er '
  # Reject control characters, Unicode line breaks and bidi formatting.
  def clean: type=="string" and (explode | all(. >= 32 and (. < 127 or . > 159)
    and (. < 8232 or . > 8238) and (. < 8294 or . > 8297)));
  .options | arrays | select(length >= 1 and length <= 3)
  | select(all(.[]; (.command | clean and test("[^[:space:]]")) and (.label | clean)))
  | reduce .[] as $item ([]; if any(.[]; .command == $item.command) then . else .+[$item] end)
  | .[] | .command + "\t" + .label
' "$tmp/answer" >"$tmp/rows" 2>/dev/null || die "invalid command response"

if [[ $picker == 1 ]]; then
  # Parse only. A malformed alternative shouldn't hide the valid ones.
  count=0
  while IFS=$'\t' read -r command label; do
    if zsh -fn -c "$command" </dev/null 2>/dev/null; then
      printf '%s\t%s\n' "$command" "$label"
      (( count += 1 ))
    fi
  done < "$tmp/rows"
  (( count )) || die "no syntactically valid zsh command"
else
  cut -f1 "$tmp/rows"
  id=$(jq -Rr 'fromjson? | objects | select(.type=="thread.started") | .thread_id' "$tmp/events" | tail -1)
  id=${id:-$thread}
  if [[ -n $id ]]; then
    next=$(mktemp "$dir/last.XXXXXXXX")
    jq -n --arg cwd "$PWD" --arg thread "$id" '{cwd:$cwd, at:now, thread:$thread}' > "$next"
    mv -f "$next" "$dir/last.json"
  fi
fi
