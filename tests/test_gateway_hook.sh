#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
litellm=$(command -v "${LITELLM_BIN:-litellm}")
# The hook imports litellm, so run it with the interpreter the litellm launcher uses.
python=$(sed -n '1s/^#!//p' "$litellm")

# Sends requests through LiteLLM to a fake vLLM and checks the body that arrives there.
LITELLM_LOCAL_MODEL_COST_MAP=True PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=$root/gateway "$python" - <<'PY'
import asyncio
import json
import threading
from http.server import BaseHTTPRequestHandler, HTTPServer

import litellm
from portable_cluster_down import callback

received = []


class FakeVLLM(BaseHTTPRequestHandler):
    def do_POST(self):
        received.append(json.loads(self.rfile.read(int(self.headers["Content-Length"]))))
        body = json.dumps({
            "id": "x", "object": "chat.completion", "created": 1, "model": "qwen",
            "choices": [{"index": 0, "finish_reason": "stop", "message": {"role": "assistant", "content": "ok"}}],
            "usage": {"prompt_tokens": 1, "completion_tokens": 1, "total_tokens": 2},
        }).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


server = HTTPServer(("127.0.0.1", 0), FakeVLLM)
threading.Thread(target=server.serve_forever, daemon=True).start()
litellm.callbacks = [callback]


async def send(call, messages, alias="qwen", **params):
    data = await callback.async_pre_call_hook(None, None, {"model": alias, "messages": messages, **params}, "completion")
    data.update(model="hosted_vllm/qwen", api_base=f"http://127.0.0.1:{server.server_port}/v1", api_key="stub")
    await call(**data)
    return received[-1]


async def main():
    chat, anthropic = litellm.acompletion, litellm.anthropic.messages.acreate
    user = {"role": "user", "content": "hi"}

    sent = await send(chat, [
        {**user, "reasoning_content": "not thinking"},
        {"role": "assistant", "content": "a", "reasoning_content": "plan"},
        {"role": "assistant", "content": "b", "reasoning": "kept", "reasoning_content": "other"},
        {"role": "assistant", "content": "c"},
        {"role": "assistant", "content": "d", "reasoning_content": [{"type": "text", "text": "not a string"}]},
        user,
    ])
    assert [m.get("reasoning") for m in sent["messages"]] == [None, "plan", "kept", None, None, None], sent
    assert sent["chat_template_kwargs"] == {"reasoning_effort": "low", "preserve_thinking": True}, sent

    # Claude Code: thinking blocks, with a tool call and alone.
    thinking = {"type": "thinking", "thinking": "PLAN", "signature": "s"}
    sent = await send(anthropic, [
        user,
        {"role": "assistant", "content": [thinking, {"type": "tool_use", "id": "t1", "name": "f", "input": {}}]},
        {"role": "user", "content": [{"type": "tool_result", "tool_use_id": "t1", "content": "r"}]},
        {"role": "assistant", "content": [thinking]},
        user,
    ], alias="qwen-plan", max_tokens=8)
    assert [m.get("reasoning") for m in sent["messages"]] == [None, "PLAN", None, "PLAN", None], sent
    assert sent["messages"][1]["tool_calls"][0]["id"] == "t1" and sent["messages"][3]["content"] == "", sent
    assert sent["chat_template_kwargs"] == {"reasoning_effort": "xhigh", "preserve_thinking": True}, sent

    # No replayed thinking: preserve_thinking stays on, so it never changes within a conversation.
    plain = [user, {"role": "assistant", "content": "a"}, user]
    for call, params in ((chat, {}), (anthropic, {"max_tokens": 8})):
        sent = await send(call, plain, **params)
        assert sent["chat_template_kwargs"] == {"reasoning_effort": "low", "preserve_thinking": True}, sent
        assert all("reasoning" not in m for m in sent["messages"]), sent

    sent = await send(chat, plain, alias="qwen-medium")
    assert sent["chat_template_kwargs"] == {"reasoning_effort": "medium", "preserve_thinking": True}, sent

    # A client's own effort, top-level or in a literal extra_body, never reaches vLLM: Qwen3.8's template rejects OpenAI's "high".
    for call, params in ((chat, {"reasoning_effort": "high"}),
                         (chat, {"extra_body": {"reasoning_effort": "high", "thinking": {"type": "enabled"}}}),
                         (anthropic, {"max_tokens": 8, "thinking": {"type": "enabled", "budget_tokens": 32000}})):
        sent = await send(call, plain, alias="qwen-plan", **params)
        assert "reasoning_effort" not in sent and "thinking" not in sent, sent
        assert sent["chat_template_kwargs"] == {"reasoning_effort": "xhigh", "preserve_thinking": True}, sent

    # A client's own chat_template_kwargs win.
    sent = await send(chat, [user, {"role": "assistant", "content": "a", "reasoning_content": "plan"}, user],
                      extra_body={"chat_template_kwargs": {"preserve_thinking": False}})
    assert sent["chat_template_kwargs"] == {"reasoning_effort": "low", "preserve_thinking": False}, sent


asyncio.run(main())
print("gateway hook ok")
PY
