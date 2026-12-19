#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
tmp=$(mktemp -d /tmp/pc-run.XXXXXX)
cleanup() {
    local pid_file pid
    for pid_file in "$tmp"/*.pid; do
        if [[ -f $pid_file ]]; then
            read -r pid < "$pid_file"
            kill "$pid" 2>/dev/null || true
        fi
    done
    rm -rf -- "$tmp"
}
trap cleanup EXIT

limit=$(command -v timeout || command -v gtimeout)
export HOME="$tmp/home" TEST_DIR="$tmp"
export VLLM_API_KEY=stub-vllm TS_AUTHKEY=stub-tailscale VLLM_EXTRA_ARGS='--max-num-seqs 1' MODEL_ID=stub MAX_MODEL_LEN=1
mkdir -p "$tmp/bin" "$tmp/node" "$HOME/.portable-cluster/vllm/bin"
export PATH="$tmp/bin:$PATH"

cat > "$tmp/bin/sudo" <<'EOF'
#!/usr/bin/env bash
case "$1" in
    shutdown) exit 0 ;;
    tailscale|nohup) exec "$@" ;;
    *) exit 2 ;;
esac
EOF
cat > "$tmp/bin/tailscale" <<'EOF'
#!/usr/bin/env bash
case "$3" in
    status) exit 1 ;;
    up)
        until [[ -s $TEST_DIR/daemon.pid ]]; do /bin/sleep 0.1; done
        exit "$UP_STATUS"
        ;;
    serve) exit 0 ;;
    logout)
        kill -0 "$(cat "$TEST_DIR/daemon.pid")" && touch "$TEST_DIR/logout"
        ;;
    *) exit 2 ;;
esac
EOF
cat > "$tmp/bin/tailscaled" <<'EOF'
#!/usr/bin/env bash
echo "$$" > "$TEST_DIR/daemon.pid"
exec /bin/sleep 300
EOF
# Skip the socket polling delay. The up stub waits for the daemon's PID file.
cat > "$tmp/bin/sleep" <<'EOF'
#!/usr/bin/env bash
if [[ $1 != 1 ]]; then exec /bin/sleep "$@"; fi
EOF
cat > "$HOME/.portable-cluster/vllm/bin/vllm" <<'EOF'
#!/usr/bin/env bash
echo "$$" > "$TEST_DIR/vllm.pid"
exec sleep 300
EOF
cat > "$tmp/node/watchdog.sh" <<'EOF'
until [[ -s $TEST_DIR/vllm.pid ]]; do sleep 0.1; done
touch "$TEST_DIR/watchdog-exited"
EOF
chmod +x "$tmp/bin/"* "$HOME/.portable-cluster/vllm/bin/vllm"
# Bash before 5.1 cannot wait -n for a PID list. Wait for the watchdog
# specifically in that case, and pass cleanup's wait through to Bash.
cat > "$tmp/run.sh" <<'EOF'
if (( BASH_VERSINFO[0] < 5 || ( BASH_VERSINFO[0] == 5 && BASH_VERSINFO[1] < 1 ) )); then
    wait() {
        if [[ ${1:-} == -n ]]; then
            builtin wait "$3"
        else
            builtin wait "$@"
        fi
    }
fi
EOF
ruby -ryaml -e 'print YAML.load_file(ARGV.fetch(0)).fetch("run")' "$root/cluster.yaml" >> "$tmp/run.sh"

cd "$tmp"
for up_status in 0 42; do
    status=0
    UP_STATUS=$up_status "$limit" --kill-after=1s 10s bash --norc -i ./run.sh > run.log 2>&1 || status=$?
    if [[ $status != "$up_status" || ! -f logout ]] ||
        ! kill -0 "$(cat daemon.pid 2>/dev/null)" 2>/dev/null; then
        cat run.log >&2
        echo "test_run_section: expected exit $up_status and logout with tailscaled alive, got exit $status" >&2
        exit 1
    fi
    if (( up_status == 0 )); then
        [[ -f watchdog-exited ]] || exit 1
    fi
    kill "$(cat daemon.pid)"
    rm -f daemon.pid vllm.pid logout
done
echo 'test_run_section: passed'
