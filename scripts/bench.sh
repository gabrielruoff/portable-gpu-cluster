#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 1 || ! $1 =~ ^[1-9][0-9]{0,10}$ ]]; then
  echo 'Usage: scripts/bench.sh BOOT_START_EPOCH (capture with date +%s before launch)' >&2
  exit 2
fi
boot_start=$1
if ((boot_start > $(date +%s))); then
  echo 'BOOT_START_EPOCH is in the future.' >&2
  exit 2
fi

if [[ -z ${VLLM_API_KEY:-} && -r "$HOME/.config/portable-cluster/env" ]]; then
  # shellcheck source=/dev/null
  source "$HOME/.config/portable-cluster/env"
fi
: "${VLLM_API_KEY:?Set VLLM_API_KEY or configure ~/.config/portable-cluster/env}"

base_url=http://pc-gpu:8000/v1
auth_header="Authorization: Bearer $VLLM_API_KEY"
deadline=$((boot_start + 1800))
until curl -q -fsS --connect-timeout 2 --max-time 3 --noproxy pc-gpu \
  -H "$auth_header" "$base_url/models" 2>/dev/null |
  jq -e 'any(.data[]; .id == "qwen")' >/dev/null; do
  if (($(date +%s) >= deadline)); then
    echo 'Model qwen did not become reachable within 30 minutes of launch.' >&2
    exit 1
  fi
  sleep 2
done
printf 'Boot to healthy: %d s\n' "$(($(date +%s) - boot_start))"

results=$(mktemp -d)
trap 'rm -rf -- "$results"' EXIT
scenarios=(
  'Authentication middleware rejects valid sessions after token refresh.'
  'An hourly task runs twice when two workers acquire the same job.'
  'An API response loses pagination after filtering unauthorized resources.'
)

request() {
  local agent=$1 scenario=$2
  jq -n --arg scenario "$scenario" '{
    model: "qwen",
    max_tokens: 1024,
    temperature: 0,
    tool_choice: "auto",
    tools: [
      {type: "function", function: {name: "read_file", description: "Read a repository file",
        parameters: {type: "object", properties: {path: {type: "string"}}, required: ["path"]}}}
    ],
    messages: [
      {role: "system", content: "You are a repository coding agent. Propose a patch and targeted regression tests using the evidence supplied."},
      {role: "user", content: ("Investigate this bug: " + $scenario + " Use the issue notes below and explain the patch without requesting more files.")},
      {role: "assistant", tool_calls: [{id: "read_1", type: "function", function: {name: "read_file", arguments: "{\"path\":\"issue.md\"}"}}]},
      {role: "tool", tool_call_id: "read_1", content: ("issue.md: " + $scenario + " It reproduces only in production-like integration tests. Include how to make the regression deterministic.")}
    ]
  }' | curl -q -fsS --connect-timeout 5 --max-time 300 --noproxy pc-gpu \
    -H "$auth_header" -H 'Content-Type: application/json' --data-binary @- \
    --output "$results/$agent.json" --write-out '%{time_total}\n' \
    "$base_url/chat/completions"
}

start=$(jq -n now)
pids=()
for index in "${!scenarios[@]}"; do
  request "$index" "${scenarios[$index]}" >"$results/$index.time" &
  pids+=("$!")
done
failed=0
for pid in "${pids[@]}"; do
  wait "$pid" || failed=1
done
end=$(jq -n now)

total=0
for index in "${!scenarios[@]}"; do
  if tokens=$(jq -er '.usage.completion_tokens | select(type == "number" and . > 0)' "$results/$index.json") &&
    read -r elapsed <"$results/$index.time"; then
    rate=$(awk -v tokens="$tokens" -v elapsed="$elapsed" 'BEGIN {printf "%.2f", tokens / elapsed}')
    printf 'Agent %d: %d completion tokens in %s s (%s tok/s)\n' "$((index + 1))" "$tokens" "$elapsed" "$rate"
    total=$((total + tokens))
  else
    failed=1
    printf 'Agent %d did not report valid completion-token usage.\n' "$((index + 1))" >&2
  fi
done
((failed == 0)) || exit 1
awk -v tokens="$total" -v start="$start" -v end="$end" \
  'BEGIN {printf "Aggregate: %d completion tokens in %.2f s (%.2f tok/s)\n", tokens, end - start, tokens / (end - start)}'
