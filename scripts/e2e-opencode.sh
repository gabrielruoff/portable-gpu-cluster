#!/usr/bin/env bash
set -euo pipefail

: "${LITELLM_MASTER_KEY:?Export LITELLM_MASTER_KEY before running the live GPU test}"
export LITELLM_MASTER_KEY
repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
model=${1:-qwen}  # or qwen-medium, qwen-plan
[[ $model == qwen || $model == qwen-medium || $model == qwen-plan ]] ||
  { echo "usage: $0 [qwen|qwen-medium|qwen-plan]" >&2; exit 2; }
command -v opencode >/dev/null
command -v jq >/dev/null

logs=$(mktemp -d "${TMPDIR:-/tmp}/pc-opencode-e2e.XXXXXX")
printf 'OpenCode logs: %s\n' "$logs"
export OPENCODE_CONFIG="$repo/clients/opencode.json" OPENCODE_CONFIG_DIR= OPENCODE_CONFIG_CONTENT=
export OPENCODE_DISABLE_PROJECT_CONFIG=true OPENCODE_DISABLE_AUTOUPDATE=true OPENCODE_DISABLE_MODELS_FETCH=true
export OPENCODE_PERMISSION='{"*":"deny","read":"allow"}'
export NO_PROXY=127.0.0.1 no_proxy=127.0.0.1

cd "$repo"
files=(PLAN.md clients/README.md research/connectivity.md)
pids=()
trap 'kill "${pids[@]}" 2>/dev/null || true; exit 130' INT
trap 'kill "${pids[@]}" 2>/dev/null || true; exit 143' TERM
for i in "${!files[@]}"; do
  agent="agent-$((i + 1))"
  XDG_CONFIG_HOME="$logs/config" XDG_DATA_HOME="$logs/$agent/data" XDG_STATE_HOME="$logs/$agent/state" \
    opencode run --standalone --agent plan --format json --model "portable-cluster/$model" \
      "Use the read tool to read ${files[$i]}, then summarize its purpose in one sentence." \
      >"$logs/$agent.jsonl" 2>"$logs/$agent.stderr" &
  pids+=("$!")
done

failed=0
for i in "${!pids[@]}"; do
  agent="agent-$((i + 1))"
  if wait "${pids[$i]}" && jq -es --arg file "${files[$i]}" '
    all(.[]; .type != "error") and
    any(.[];
      .type == "tool_use" and .part.tool == "read" and .part.state.status == "completed"
      and ((.part.state.input.path // .part.state.input.filePath) | . == $file or endswith("/" + $file))
    ) and
    any(.[]; .type == "text" and (.part.text | test("\\S")))
  ' "$logs/$agent.jsonl" >/dev/null; then
    printf 'PASS %s read %s and returned text\n' "$agent" "${files[$i]}"
  else
    printf 'FAIL %s, see %s/%s.{jsonl,stderr}\n' "$agent" "$logs" "$agent" >&2
    failed=1
  fi
done
exit "$failed"
