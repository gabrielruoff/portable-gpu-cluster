#!/usr/bin/env bash
set -euo pipefail

: "${LITELLM_MASTER_KEY:?Export LITELLM_MASTER_KEY from your portable-cluster env file}"
unset ANTHROPIC_API_KEY CLAUDE_CODE_USE_BEDROCK CLAUDE_CODE_USE_VERTEX CLAUDE_CODE_USE_FOUNDRY
export ANTHROPIC_BASE_URL=http://127.0.0.1:4000
export ANTHROPIC_AUTH_TOKEN="$LITELLM_MASTER_KEY"
export ANTHROPIC_MODEL=qwen
export ANTHROPIC_DEFAULT_HAIKU_MODEL=qwen
export CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1

if [[ -x "$HOME/.local/bin/claude" ]]; then
  exec "$HOME/.local/bin/claude" "$@"
fi
exec claude "$@"
