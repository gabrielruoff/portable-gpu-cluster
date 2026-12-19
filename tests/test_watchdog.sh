#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export TEST_DIR="$tmp"

cat > "$tmp/curl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ ${*: -1} == http://127.0.0.1:8000/health ]]; then
    [[ $METRICS != unhealthy ]]
    exit
fi
[[ ${*: -1} == http://127.0.0.1:8000/metrics ]]
if [[ $METRICS == unavailable ]]; then exit 22; fi
count=0
if [[ -f $TEST_DIR/polls ]]; then read -r count < "$TEST_DIR/polls"; fi
count=$((count + 1))
echo "$count" > "$TEST_DIR/polls"
running=0 waiting=0 completed=0
case "$METRICS" in
    idle) ;;
    running) running=1 ;;
    waiting) waiting=1 ;;
    completions) completed=$count ;;
    *) exit 2 ;;
esac
cat <<METRICS
# TYPE vllm:num_requests_running gauge
vllm:num_requests_running{model_name="qwen",engine="0"} $running.0
vllm:num_requests_waiting{model_name="qwen",engine="0"} $waiting.0
vllm:request_success_total{model_name="qwen",engine="0",finished_reason="stop"} ${completed}.0e+00
vllm:request_success_total{model_name="qwen",engine="0",finished_reason="length"} 0.0
METRICS
EOF
cat > "$tmp/shutdown" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
touch "$TEST_DIR/shutdown-attempted"
exit 1
EOF
cp "$tmp/shutdown" "$tmp/sudo"
chmod +x "$tmp/curl" "$tmp/shutdown" "$tmp/sudo"
export PATH="$tmp:$PATH"
export PC_WATCHDOG_POLL_SECONDS=1 PC_WATCHDOG_IDLE_SECONDS=1 PC_WATCHDOG_MAX_SECONDS=3
export PC_WATCHDOG_STARTUP_SECONDS=1

expect_exit() {
    local output
    rm -f -- "$tmp/polls" "$tmp/shutdown-attempted"
    if ! output=$(METRICS="$1" "$root/node/watchdog.sh" 2>&1) ||
        [[ $output != *"$2, ending the job"* || -e $tmp/shutdown-attempted ]]; then
        echo "test_watchdog: expected a clean exit without shutdown for $1 ($2), got $output" >&2
        exit 1
    fi
}

expect_exit idle 'idle limit reached'
expect_exit running 'maximum runtime reached'
expect_exit waiting 'maximum runtime reached'
expect_exit completions 'maximum runtime reached'
expect_exit unavailable 'maximum runtime reached'
status=0
output=$(METRICS=unhealthy "$root/node/watchdog.sh" 2>&1) || status=$?
if [[ $status != 1 || $output != *'vLLM never became healthy, ending the job'* || -e $tmp/shutdown-attempted ]]; then
    echo "test_watchdog: expected startup failure without shutdown, got exit $status: $output" >&2
    exit 1
fi
echo 'test_watchdog: passed'
