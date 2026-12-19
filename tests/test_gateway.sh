#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
litellm=${LITELLM_BIN:-litellm}
base=http://127.0.0.1:4000
test_dir=$(mktemp -d)
pid=

cleanup() {
    if [[ -n "$pid" ]]; then
        kill "$pid" 2>/dev/null || true
        wait "$pid" 2>/dev/null || true
    fi
    rm -rf -- "$test_dir"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

request() {
    curl --noproxy '*' --silent --show-error --max-time 20 "$@"
}

if request --connect-timeout 1 "$base" >/dev/null 2>&1; then
    printf 'Port 4000 is already in use.\n' >&2
    exit 1
fi
if request --max-time 3 http://pc-gpu:8000/health >/dev/null 2>&1; then
    printf 'This test requires pc-gpu:8000 to be unreachable.\n' >&2
    exit 1
fi

export LITELLM_MASTER_KEY=sk-gateway-test-master
export VLLM_API_KEY=sk-gateway-test-upstream
export LITELLM_LOCAL_MODEL_COST_MAP=True
export DISABLE_ADMIN_UI=True
export PYTHONDONTWRITEBYTECODE=1
export PYTHONPATH=$test_dir
export NO_PROXY=pc-gpu,127.0.0.1
export no_proxy=$NO_PROXY
"$root/gateway/install.sh" --write-hook > "$test_dir/portable_cluster_down.py"
"$litellm" --config "$root/gateway/litellm.yaml" --host 127.0.0.1 --port 4000 \
    > "$test_dir/proxy.log" 2>&1 &
pid=$!

ready=false
for ((attempt=0; attempt<100; attempt++)); do
    if request --max-time 1 --fail -H "Authorization: Bearer $LITELLM_MASTER_KEY" "$base/v1/models" \
        2>/dev/null | jq -e 'any(.data[]; .id == "qwen")' >/dev/null; then
        ready=true
        break
    fi
    kill -0 "$pid" 2>/dev/null || break
    sleep 0.2
done
if [[ "$ready" != true ]]; then
    cat "$test_dir/proxy.log" >&2
    exit 1
fi

check_error() {
    local path=$1 stream=$2 model=$3 status
    shift 3
    status=$(request -o "$test_dir/response" -w '%{http_code}' \
        -H 'Content-Type: application/json' "$@" \
        -d "{\"model\":\"$model\",\"max_tokens\":8,\"stream\":$stream,\"messages\":[{\"role\":\"user\",\"content\":\"test\"}]}" \
        "$base/v1/$path")
    if [[ "$status" != 503 ]] || ! jq -e '.error.message | contains("cluster down, run pc up")' \
        "$test_dir/response" >/dev/null; then
        printf '/v1/%s stream=%s model=%s returned HTTP %s\n' "$path" "$stream" "$model" "$status" >&2
        cat "$test_dir/response" >&2
        exit 1
    fi
    printf '/v1/%s stream=%s model=%s HTTP %s — %s\n' "$path" "$stream" "$model" "$status" \
        "$(jq -r .error.message "$test_dir/response")"
}

for model in qwen qwen-plan; do
    for stream in false true; do
        check_error chat/completions "$stream" "$model" -H "Authorization: Bearer $LITELLM_MASTER_KEY"
        check_error messages "$stream" "$model" -H "x-api-key: $LITELLM_MASTER_KEY" -H 'anthropic-version: 2023-06-01'
    done
done
