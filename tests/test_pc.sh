#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export HOME="$tmp/home" TEST_DIR="$tmp"
unset RUNPOD_API_KEY
config="$HOME/.config/portable-cluster"
ledger="$config/ledger.json"
mkdir -p "$config" "$tmp/bin" "$tmp/repo/profiles" "$tmp/repo/clients"
cp "$root/pc" "$tmp/repo/pc"
cp "$root/clients/opencode.json" "$tmp/repo/clients/"
touch "$tmp/repo/cluster.yaml"
pc="$tmp/repo/pc"
cat > "$config/env" <<'EOF'
VLLM_API_KEY=stub-vllm
TS_AUTHKEY=stub-tailscale
RUNPOD_API_KEY=stub-runpod
EOF
cat > "$tmp/repo/profiles/h200-qwen38-27b.env" <<'EOF'
MODEL_ID=stub/coder-next
GPUS='{RTX-PRO-6000:1,H100-NVL:1}'
MAX_MODEL_LEN=65536
CLIENT_CONTEXT=50000
VLLM_EXTRA_ARGS='--max-num-seqs 4'
HOURLY_EST=10
PROFILE_WARNING='stub warning'
EOF

cat > "$tmp/bin/sky" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "$TEST_DIR/sky.log"
case "$1" in
    cost-report)
        [[ $* == 'cost-report --days 0 -o json' ]]
        [[ -f $TEST_DIR/cost.json ]] || exit 1
        cat "$TEST_DIR/cost.json"
        ;;
    status)
        if [[ -f $TEST_DIR/init ]]; then
            echo '[{"name":"pc","status":"INIT"}]'
        elif [[ -f $TEST_DIR/up ]]; then
            echo '[{"name":"pc","status":"UP"}]'
        else
            echo '[]'
        fi
        ;;
    launch)
        [[ $* == *'--gpus {RTX-PRO-6000:1,H100-NVL:1}'* ]]
        [[ $* == *'--detach-run'* && $* == *'-i 1 --down'* ]]
        [[ $* == *'cluster.yaml -y' && -f cluster.yaml ]]
        [[ $MODEL_ID == stub/coder-next && $MAX_MODEL_LEN == 65536 ]]
        [[ $VLLM_EXTRA_ARGS == '--max-num-seqs 4' && $VLLM_API_KEY == stub-vllm ]]
        [[ $TS_AUTHKEY == stub-tailscale && -z ${RUNPOD_API_KEY+x} && -z $HF_TOKEN ]]
        touch "$TEST_DIR/up"
        [[ ! -f $TEST_DIR/fail-launch ]]
        ;;
    down) rm -f -- "$TEST_DIR/up" ;;
    logs) echo 'stub logs' ;;
    *) exit 2 ;;
esac
EOF
cat > "$tmp/bin/ssh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf 'ssh %s\n' "$*" >> "$TEST_DIR/sky.log"
[[ ! -f $TEST_DIR/fail-ssh ]]
if [[ ${*: -1} == *'http://127.0.0.1:8000/health'* ]]; then
    [[ $* == '-n -o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=15 -o ServerAliveCountMax=2 pc '* ]] || exit 2
    [[ -f $TEST_DIR/up ]]
    jq -e 'all(.sessions[]; .stop != null)' "$HOME/.config/portable-cluster/ledger.json" >/dev/null
    if [[ -f $TEST_DIR/hang-ssh ]]; then
        touch "$TEST_DIR/ssh-hung"
        exec /bin/sleep 60
    fi
fi
EOF
cat > "$tmp/bin/curl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ ${*: -1} == http://pc-gpu:8000/health && -f $TEST_DIR/up && ! -f $TEST_DIR/no-tailnet ]]
EOF
cat > "$tmp/bin/tailscale" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ $* == 'status --json' ]]
if [[ -f $TEST_DIR/tailscale.json ]]; then cat "$TEST_DIR/tailscale.json"; else echo '{"Peer":{}}'; fi
EOF
printf '#!/bin/sh\n' > "$tmp/bin/sleep"
printf '#!/bin/sh\n' > "$tmp/bin/opencode"
cat > "$tmp/bin/date" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
case "$*" in
    '+%s') echo "$TEST_NOW" ;;
    '-u +%Y-%m-01T00:00:00Z') echo 2026-12-01T00:00:00Z ;;
    *) exit 2 ;;
esac
EOF
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH"
export TEST_NOW
month=$(jq -n '"2026-12-01T00:00:00Z" | fromdateiso8601')
TEST_NOW=$((month + 14400))

fail() { echo "test_pc: $*" >&2; exit 1; }
contains() { [[ $1 == *"$2"* ]] || fail "expected '$2' in '$1'"; }
refuses_budget() {
    local output
    if output=$("$pc" up 2>&1); then fail 'launch passed the budget gate'; fi
    contains "$output" 'monthly budget reached'
    if grep -q '^launch ' "$TEST_DIR/sky.log"; then fail 'budget refusal called launch'; fi
}

jq -n --argjson m "$month" \
    '{sessions:[{start:$m,stop:($m + 3600),profile:"test",hourly:250}]}' > "$ledger"
refuses_budget

# One hour from the prior month is excluded. The ongoing session adds $10.
jq -n --argjson m "$month" \
    '{sessions:[
        {start:($m-7200),stop:($m-3600),profile:"test",hourly:1000},
        {start:($m-3600),stop:($m+3600),profile:"test",hourly:10},
        {start:($m+3600),stop:($m+10800),profile:"test",hourly:10},
        {start:($m+10800),stop:null,profile:"h200-qwen38-27b",hourly:10}
    ]}' > "$ledger"
touch "$TEST_DIR/up"
output=$("$pc" status)
contains "$output" 'State: UP'
contains "$output" 'Profile: h200-qwen38-27b'
contains "$output" 'Uptime: 1h 00m 00s'
contains "$output" "Session: \$10.00"
contains "$output" "Month: \$40.00"
echo '[]' > "$TEST_DIR/cost.json"
: > "$TEST_DIR/sky.log"
"$pc" down
jq -e --argjson now "$TEST_NOW" '.sessions[-1].stop == $now' "$ledger" >/dev/null
[[ $(cat "$TEST_DIR/sky.log") == $'status --refresh -o json pc\nssh -n -o BatchMode=yes -o ConnectTimeout=10 pc $(command -v sudo) tailscale --socket ~/.portable-cluster/tailscaled.sock logout\ndown -y pc\ncost-report --days 0 -o json' ]] ||
    fail 'expected an UP check and non-interactive Tailscale logout before SkyPilot teardown'
contains "$("$pc" status)" 'State: DOWN'

# An old open session would reach $320 with the 8h fallback. Use the last
# interval of its matching history row, ignoring other clusters and sessions.
TEST_NOW=$((month + 86400))
started=$((month + 21600))
ended=$((started + 3600))
jq -n --argjson start "$started" \
    '{sessions:[{start:$start,stop:null,profile:"test",hourly:40}]}' > "$ledger"
rm "$TEST_DIR/cost.json"
contains "$("$pc" status)" "Month: \$320.00"
jq -n --argjson start "$started" --argjson end "$ended" '
    [{name:"pc", total_cost:999, usage_intervals:[[($start+7200), ($start+7500)]]},
     {name:"pc", total_cost:999, usage_intervals:[[($start-61), ($start+7200)]]},
     {name:"other", total_cost:999, usage_intervals:[[($start-60), ($start+7200)]]},
     {name:"pc", total_cost:999, usage_intervals:[[($start-60), ($start+600)], [($start+900), $end]]}]
' > "$TEST_DIR/cost.json"
output=$("$pc" status)
contains "$output" "Session: \$40.00"
contains "$output" "Month: \$40.00"
jq -e '.sessions[-1].stop == null' "$ledger" >/dev/null
: > "$TEST_DIR/sky.log"
mkdir -p "$HOME/.config/opencode"
echo '{"provider":{"portable-cluster":{"options":{"apiKey":"keep"},"models":{"qwen":{"limit":{"context":1}},"mine":{}}}}}' \
    > "$tmp/dotfiles-opencode.json"
ln -sf "$tmp/dotfiles-opencode.json" "$HOME/.config/opencode/opencode.json"
output=$(PROFILE_WARNING=leaked CLIENT_CONTEXT=1 "$pc" up 2>&1)
contains "$output" 'h200-qwen38-27b ready'
contains "$output" 'pc: warning: stub warning'
[[ $output != *leaked* ]] || fail 'PROFILE_WARNING leaked in from the environment'
[[ $(head -n 2 "$TEST_DIR/sky.log") == $'status --refresh -o json pc\ncost-report --days 0 -o json' ]] ||
    fail 'expected a state refresh before reading cost history'
jq -e --argjson now "$TEST_NOW" --argjson end "$ended" '
    .sessions[0].stop == $end and
    .sessions[-1] == {start:$now, stop:null, profile:"h200-qwen38-27b", hourly:10}
' "$ledger" >/dev/null
jq -e '.provider["portable-cluster"].models | (keys == ["qwen", "qwen-medium", "qwen-plan"])
    and all(.[]; .limit.context == 50000) and .qwen.limit.output == 25000
    and .["qwen-plan"].limit.output == 25000' "$config/opencode.json" >/dev/null ||
    fail 'opencode.json models or context do not match CLIENT_CONTEXT'
jq -e '.provider["portable-cluster"] | .options.apiKey == "keep" and (.models | keys == ["mine", "qwen", "qwen-medium", "qwen-plan"])
    and .models["qwen-plan"].limit.context == 50000 and .models.qwen.limit.context == 50000' \
    "$HOME/.config/opencode/opencode.json" >/dev/null || fail 'global opencode.json was not synced'
[[ -L $HOME/.config/opencode/opencode.json ]] || fail 'global opencode.json symlink was replaced'
contains "$("$pc" logs)" 'stub logs'
touch "$TEST_DIR/fail-ssh"
"$pc" down
[[ ! -f $TEST_DIR/up ]]

# A failed cost report leaves the ledger open for retry. Down still tears down.
jq -n --argjson start "$started" \
    '{sessions:[{start:$start,stop:null,profile:"test",hourly:10}]}' > "$ledger"
cp "$ledger" "$TEST_DIR/open-ledger.json"
rm "$TEST_DIR/cost.json"
: > "$TEST_DIR/sky.log"
if output=$("$pc" up 2>&1); then fail 'up succeeded with failed cost history'; fi
contains "$output" 'could not read SkyPilot cost history, retry, or set .stop by hand in'
cmp -s "$ledger" "$TEST_DIR/open-ledger.json" || fail 'up changed the ledger after failed cost history'
if grep -q '^launch ' "$TEST_DIR/sky.log"; then fail 'up launched after failed cost history'; fi
touch "$TEST_DIR/up"
if output=$("$pc" down 2>&1); then fail 'down succeeded with failed cost history'; fi
contains "$output" 'could not read SkyPilot cost history, retry, or set .stop by hand in'
cmp -s "$ledger" "$TEST_DIR/open-ledger.json" || fail 'down changed the ledger after failed cost history'
[[ ! -f $TEST_DIR/up ]] || fail 'down skipped teardown'

# Teardown runs before the lock; a stale lock names the way out. INIT gets the logout.
mkdir "$config/ledger.lock"
touch "$TEST_DIR/up" "$TEST_DIR/init"
: > "$TEST_DIR/sky.log"
if output=$("$pc" down 2>&1); then fail 'down ignored a held lock'; fi
contains "$output" "rmdir $config/ledger.lock if no pc command is running"
[[ ! -f $TEST_DIR/up ]] || fail 'down waited for the lock before teardown'
grep -q '^ssh .*logout' "$TEST_DIR/sky.log" || fail 'down skipped logout in INIT'
rmdir "$config/ledger.lock"
rm -f "$TEST_DIR/init" "$TEST_DIR/fail-ssh"

# A history interval closed by a late refresh is capped at 8h plus 1h slack.
jq -n --argjson start "$started" --argjson now "$TEST_NOW" \
    '[{name:"pc",usage_intervals:[[$start,$now]]}]' > "$TEST_DIR/cost.json"
: > "$TEST_DIR/sky.log"
"$pc" down
jq -e '.sessions[0].stop == .sessions[0].start + 9 * 3600' "$ledger" >/dev/null
if grep -q '^ssh ' "$TEST_DIR/sky.log"; then fail 'down tried SSH against an absent cluster'; fi

# A successful cost report without a matching row uses the original 8h cap.
cp "$TEST_DIR/open-ledger.json" "$ledger"
jq -n --argjson start "$started" --argjson end "$ended" \
    '[{name:"other",usage_intervals:[[$start,$end]]}]' > "$TEST_DIR/cost.json"
contains "$("$pc" up)" 'h200-qwen38-27b ready'
jq -e '.sessions[0].stop == .sessions[0].start + 8 * 3600' "$ledger" >/dev/null
"$pc" down

# vLLM healthy on the node but the tailnet path blocked: up still succeeds, records
# the session, and tells the user how to fix access.
touch "$TEST_DIR/no-tailnet"
output=$("$pc" up 2>&1) || fail 'up failed when only the tailnet path was blocked'
contains "$output" 'unreachable from this Mac'
jq -e '.sessions[-1].stop == null' "$ledger" >/dev/null || fail 'session not recorded as open'
"$pc" down
rm -f "$TEST_DIR/no-tailnet"

# A leftover pc-gpu device blocks the launch before anything bills; pc-gpu-1 does not count.
echo '{"Peer":{"a":{"DNSName":"pc-gpu.tail.ts.net.","Online":false},"b":{"DNSName":"pc-gpu-1.tail.ts.net.","Online":true}}}' \
    > "$TEST_DIR/tailscale.json"
: > "$TEST_DIR/sky.log"
if output=$("$pc" up 2>&1); then fail 'up launched with a stale pc-gpu device'; fi
contains "$output" 'tailnet already has an offline pc-gpu device'
if grep -q '^launch ' "$TEST_DIR/sky.log"; then fail 'stale pc-gpu check ran after launch'; fi
echo '{"Peer":{"b":{"DNSName":"pc-gpu-1.tail.ts.net.","Online":true}}}' > "$TEST_DIR/tailscale.json"
contains "$("$pc" up)" 'h200-qwen38-27b ready'
"$pc" down
rm -f "$TEST_DIR/tailscale.json"

if command -v timeout >/dev/null; then
    touch "$TEST_DIR/hang-ssh"
    if output=$(PC_READY_TIMEOUT=2 timeout --kill-after=1s 10 "$pc" up 2>&1); then
        fail 'hung SSH returned success'
    fi
    contains "$output" 'timed out waiting for vLLM health'
    [[ -f $TEST_DIR/ssh-hung ]] || fail 'SSH stub never reached the hang'
    [[ ! -f $TEST_DIR/up ]] || fail 'readiness timeout skipped teardown'
    rm -f "$TEST_DIR/hang-ssh"
fi

touch "$TEST_DIR/fail-launch"
if output=$("$pc" up 2>&1); then fail 'failed launch returned success'; fi
contains "$output" 'requesting teardown'
[[ ! -f $TEST_DIR/up ]]
jq -e 'all(.sessions[]; .stop != null)' "$ledger" >/dev/null
echo 'test_pc: passed'
