import httpx
from fastapi import HTTPException
from litellm.integrations.custom_logger import CustomLogger
from litellm.types.utils import CallTypes

# Set here, not as extra_body in litellm.yaml: LiteLLM lets a client's chat_template_kwargs replace that whole dict.
# Models whose chat template lacks reasoning_effort (Coder-Next, Qwen3.6) ignore it.
REASONING_EFFORT = {"qwen": "low", "qwen-medium": "medium", "qwen-plan": "xhigh"}
# preserve_thinking: Qwen3.6 is trained to reread its own thinking; without it agents forget their plan and stop closing <think>.
# Sent on every request, not only those that replay thinking: on Qwen3.6 it changes how every past answer is
# rendered, so a value that changed within a conversation would miss vLLM's prefix cache for the whole history.
# Qwen3.8's template already defaults to true; Coder-Next's has no thinking and ignores it.


class ClusterDown(CustomLogger):
    async def async_pre_call_hook(self, user_api_key_dict, cache, data, call_type):
        effort = REASONING_EFFORT.get(data.get("model"))
        if effort:
            # The alias picks the effort. A client's own top-level one (an opencode variant, an Anthropic thinking
            # budget) reaches the chat template with OpenAI's names, and Qwen3.8's rejects "high" with a 400.
            # LiteLLM merges a literal extra_body into the top level, so it is dropped there too.
            extra = data.get("extra_body") or {}
            for body in (data, extra):
                body.pop("reasoning_effort", None)
                body.pop("thinking", None)
            client = {**(data.get("chat_template_kwargs") or {}), **(extra.pop("chat_template_kwargs", None) or {})}
            data["chat_template_kwargs"] = {"reasoning_effort": effort, "preserve_thinking": True, **client}
        return data

    # Runs after LiteLLM turns /v1/messages thinking blocks into reasoning_content, so both APIs look the same here.
    async def async_pre_call_deployment_hook(self, kwargs, call_type):
        if call_type != CallTypes.acompletion or kwargs.get("model") != "hosted_vllm/qwen":
            return None
        # Clients replay thinking as reasoning_content (the name LiteLLM hands out); vLLM only reads "reasoning".
        # Both stay: LiteLLM needs reasoning_content to fill in the content of a thinking-only message.
        messages = [
            {**m, "reasoning": m["reasoning_content"]}
            if m.get("role") == "assistant" and isinstance(m.get("reasoning_content"), str) and not m.get("reasoning")
            else m
            for m in kwargs.get("messages") or []
        ]
        return {**kwargs, "messages": messages}

    async def async_post_call_failure_hook(
        self, request_data, original_exception, user_api_key_dict, traceback_str=None
    ):
        if request_data.get("model") not in REASONING_EFFORT:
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
