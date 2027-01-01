#!/usr/bin/env bash
set -euo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
shopt -s nullglob dotglob

for config in "$repo"/clients/*.json "$repo"/clients/*.yaml "$repo"/clients/*.yml "$repo"/clients/*.toml; do
  case "$config" in
    *.json) jq -se 'length == 1' "$config" >/dev/null ;;
    *.yaml|*.yml) ruby -ryaml -e 'YAML.parse_stream(File.read(ARGV.fetch(0)))' "$config" ;;
    *.toml) python3 -c 'import sys, tomllib; tomllib.loads(open(sys.argv[1], encoding="utf-8").read())' "$config" ;;
  esac
  printf 'Parsed %s\n' "${config##*/}"
done
bash -n "$repo/clients/claude-code.sh"
bash -n "$repo/scripts/e2e-opencode.sh"
bash -n "$repo/scripts/eval-briefs.sh"

# Any HTTP response means the listener is up, including an auth error.
if curl -q --noproxy '*' --silent --max-time 3 --output /dev/null \
  http://127.0.0.1:4000/health/liveliness; then
  :
else
  status=$?
  if [[ "$status" == 7 ]]; then
    printf 'SKIP OpenCode prompt: no server at http://127.0.0.1:4000\n'
    exit 0
  fi
  printf 'Could not complete the port 4000 probe (curl exit %s)\n' "$status" >&2
  exit "$status"
fi

: "${LITELLM_MASTER_KEY:?Export LITELLM_MASTER_KEY to run the live OpenCode check}"
export LITELLM_MASTER_KEY
scratch=$(mktemp -d "${TMPDIR:-/tmp}/pc-client-test.XXXXXX")
cd "$scratch"
trap 'rm -rf -- "$scratch"' EXIT

XDG_CONFIG_HOME="$scratch/config" XDG_DATA_HOME="$scratch/data" XDG_STATE_HOME="$scratch/state" \
  OPENCODE_CONFIG="$repo/clients/opencode.json" OPENCODE_CONFIG_DIR= OPENCODE_CONFIG_CONTENT= \
  OPENCODE_DISABLE_PROJECT_CONFIG=true OPENCODE_DISABLE_AUTOUPDATE=true OPENCODE_DISABLE_MODELS_FETCH=true \
  OPENCODE_PERMISSION='{"*":"deny"}' NO_PROXY=127.0.0.1 no_proxy=127.0.0.1 \
  opencode run --standalone --format json --model portable-cluster/qwen \
    'Reply with exactly PC_CLIENT_OK.' >"$scratch/events.jsonl"

if ! jq -es 'all(.[]; .type != "error") and
  any(.[]; .type == "text" and (.part.text | contains("PC_CLIENT_OK")))' "$scratch/events.jsonl" >/dev/null; then
  cat "$scratch/events.jsonl" >&2
  printf 'OpenCode did not return the smoke-test marker\n' >&2
  exit 1
fi
printf 'PASS OpenCode prompt via LiteLLM\n'
