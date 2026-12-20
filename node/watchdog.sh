#!/usr/bin/env bash
set -euo pipefail

poll=${PC_WATCHDOG_POLL_SECONDS:-60}
idle=${PC_WATCHDOG_IDLE_SECONDS:-7200}
runtime=${PC_WATCHDOG_MAX_SECONDS:-28800}
startup=${PC_WATCHDOG_STARTUP_SECONDS:-1800}
for value in "$poll" "$idle" "$runtime" "$startup"; do
    if [[ ! $value =~ ^[1-9][0-9]{0,8}$ ]]; then
        echo 'watchdog intervals must be positive integer seconds' >&2
        exit 2
    fi
done

end_job() {
    echo "pc watchdog: $1, ending the job" >&2
    exit "${2:-0}"
}

read_metrics() {
    curl -q -fsS --max-time "$1" http://127.0.0.1:8000/metrics 2>/dev/null |
        awk '
            /^vllm:(num_requests_running|num_requests_waiting|request_success_total)(\{|[[:space:]])/ {
                name = $0
                sub(/[{[:space:]].*/, "", name)
                sub(/^[^{[:space:]]+(\{.*\})?[[:space:]]+/, "")
                if ($1 !~ /^[0-9]+(\.[0-9]*)?([eE][-+]?[0-9]+)?$/) {
                    invalid = 1
                    next
                }
                seen[name] = 1
                if (name == "vllm:request_success_total") completed += $1
                else active += $1
            }
            END {
                if (invalid || !seen["vllm:num_requests_running"] ||
                    !seen["vllm:num_requests_waiting"] ||
                    !seen["vllm:request_success_total"]) exit 1
                printf "%d %.17g\n", (active > 0), completed
            }'
}

SECONDS=0
startup_deadline=$((startup < runtime ? startup : runtime))
while :; do
    remaining=$((startup_deadline - SECONDS))
    if (( remaining <= 0 )); then
        (( startup <= runtime )) || end_job 'maximum runtime reached'
        end_job 'vLLM never became healthy' 1
    fi
    if curl -q -fsS --max-time "$((remaining < 5 ? remaining : 5))" \
        http://127.0.0.1:8000/health >/dev/null 2>&1; then
        break
    fi
    remaining=$((startup_deadline - SECONDS))
    if (( remaining > 0 )); then
        sleep "$((poll < remaining ? poll : remaining))"
    fi
done

last_active=$SECONDS
previous=
while :; do
    remaining=$((runtime - SECONDS))
    (( remaining > 0 )) || end_job 'maximum runtime reached'
    scrape_timeout=$((remaining < 5 ? remaining : 5))
    if sample=$(read_metrics "$scrape_timeout"); then
        read -r active completed <<< "$sample"
        if [[ $active == 1 || $completed != "$previous" ]]; then
            last_active=$SECONDS
        fi
        previous=$completed
    else
        # Scrape failures and missing metrics cannot establish idleness.
        previous=
        last_active=$SECONDS
    fi

    remaining=$((runtime - SECONDS))
    (( remaining > 0 )) || end_job 'maximum runtime reached'
    idle_remaining=$((idle - (SECONDS - last_active)))
    (( idle_remaining > 0 )) || end_job 'idle limit reached'
    delay=$((poll < remaining ? poll : remaining))
    sleep "$((delay < idle_remaining ? delay : idle_remaining))"
done
