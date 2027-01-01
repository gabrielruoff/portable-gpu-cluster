#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
litellm=$(command -v "${LITELLM_BIN:-litellm}")
# The hook imports litellm, so run it with the interpreter the litellm launcher uses.
python=$(sed -n '1s/^#!//p' "$litellm")

PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=$root/gateway "$python" - <<'PY'
import asyncio
from portable_cluster_down import callback

def run(data):
    return asyncio.run(callback.async_pre_call_hook(None, None, data, "completion"))

data = run({"model": "qwen", "messages": [
    {"role": "user", "content": "hi", "reasoning_content": "untouched"},
    {"role": "assistant", "content": "", "reasoning_content": "plan"},
    {"role": "assistant", "content": "", "reasoning": "kept", "reasoning_content": "dropped"},
]})
assert data["messages"][0] == {"role": "user", "content": "hi", "reasoning_content": "untouched"}
assert data["messages"][1] == {"role": "assistant", "content": "", "reasoning": "plan"}
assert data["messages"][2] == {"role": "assistant", "content": "", "reasoning": "kept"}
assert data["chat_template_kwargs"] == {"reasoning_effort": "low", "preserve_thinking": True}

data = run({"model": "qwen-plan", "extra_body": {"chat_template_kwargs": {"preserve_thinking": False}}})
assert data["chat_template_kwargs"] == {"reasoning_effort": "xhigh", "preserve_thinking": False}

other = {"model": "other", "messages": [{"role": "assistant", "reasoning_content": "x"}]}
assert run(dict(other)) == other
print("gateway hook ok")
PY
