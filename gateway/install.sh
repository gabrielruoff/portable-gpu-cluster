#!/usr/bin/env bash
set -euo pipefail
umask 077

# LiteLLM loads this module from PYTHONPATH. Keep the source with the installer
# so installation and the offline test use the same hook.
write_hook() {
    cat <<'PYTHON'
import httpx
from fastapi import HTTPException
from litellm.integrations.custom_logger import CustomLogger


class ClusterDown(CustomLogger):
    async def async_post_call_failure_hook(
        self, request_data, original_exception, user_api_key_dict, traceback_str=None
    ):
        if request_data.get("model") not in ("qwen", "qwen-plan"):
            return

        error = original_exception
        while error is not None:
            if isinstance(error, (httpx.ConnectError, httpx.ConnectTimeout)):
                message = "cluster down, run pc up"
                # Messages serializes the original exception after calling this hook.
                original_exception.message = message
                original_exception.status_code = 503
                return HTTPException(status_code=503, detail=message)
            error = error.__cause__ or error.__context__


callback = ClusterDown()
PYTHON
}

if [[ "${1:-}" == --write-hook ]]; then
    write_hook
    exit 0
fi

gateway_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
config_dir="$HOME/.config/portable-cluster"
env_file="$config_dir/env"
label=com.portable-cluster.litellm
domain="gui/$UID"
agents_dir="$HOME/Library/LaunchAgents"
destination="$agents_dir/$label.plist"

if [[ ! -r "$env_file" ]]; then
    printf 'Create %s from env.example first.\n' "$env_file" >&2
    exit 1
fi
unset VLLM_API_KEY LITELLM_MASTER_KEY
# shellcheck source=/dev/null
source "$env_file"
: "${VLLM_API_KEY:?Set VLLM_API_KEY in $env_file}"
: "${LITELLM_MASTER_KEY:?Set LITELLM_MASTER_KEY in $env_file}"
export -n VLLM_API_KEY LITELLM_MASTER_KEY

package='litellm[proxy]==1.114.1'
if command -v uv >/dev/null 2>&1; then
    uv tool install "$package"
    bin_dir=$(uv tool dir --bin)
elif command -v pipx >/dev/null 2>&1; then
    pipx install --force "$package"
    bin_dir=$(pipx environment --value PIPX_BIN_DIR)
else
    printf 'Install uv or pipx before installing the gateway.\n' >&2
    exit 1
fi

if [[ ! -x "$bin_dir/litellm" ]]; then
    printf 'LiteLLM executable missing from %s.\n' "$bin_dir" >&2
    exit 1
fi

mkdir -p "$agents_dir"
rendered=$(mktemp "$agents_dir/.$label.XXXXXX")
hook=$(mktemp "$config_dir/.litellm-hook.XXXXXX")
trap 'rm -f -- "$rendered" "$hook"' EXIT
write_hook > "$hook"

xml_escape() {
    local value=$1
    value=${value//&/\&amp;}
    value=${value//</\&lt;}
    value=${value//>/\&gt;}
    printf '%s' "$value"
}

while IFS= read -r line; do
    case "$line" in
        *@LITELLM@*) value="$bin_dir/litellm" ;;
        *@CONFIG@*) value="$gateway_dir/litellm.yaml" ;;
        *@HOOK_DIR@*) value="$config_dir" ;;
        *@VLLM_API_KEY@*) value=$VLLM_API_KEY ;;
        *@LITELLM_MASTER_KEY@*) value=$LITELLM_MASTER_KEY ;;
        *) printf '%s\n' "$line"; continue ;;
    esac
    printf '%s%s%s\n' "${line%%@*}" "$(xml_escape "$value")" "${line##*@}"
done < "$gateway_dir/$label.plist" > "$rendered"

plutil -lint "$rendered"
mv -f -- "$hook" "$config_dir/portable_cluster_down.py"
if launchctl print "$domain/$label" >/dev/null 2>&1; then
    launchctl bootout "$domain/$label"
    # bootout returns before the job is gone; bootstrapping too early fails with I/O error 5
    for _ in {1..50}; do launchctl print "$domain/$label" >/dev/null 2>&1 || break; sleep 0.1; done
fi
mv -f -- "$rendered" "$destination"
launchctl bootstrap "$domain" "$destination"
printf 'Gateway loaded at http://127.0.0.1:4000\n'
