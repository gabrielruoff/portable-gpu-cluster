import httpx
from fastapi import HTTPException
from litellm.integrations.custom_logger import CustomLogger

# Set here, not as extra_body in litellm.yaml: LiteLLM lets a client's chat_template_kwargs replace that whole dict.
# Models whose chat template lacks reasoning_effort (Coder-Next, Qwen3.6) ignore it.
REASONING_EFFORT = {"qwen": "low", "qwen-plan": "xhigh"}


class ClusterDown(CustomLogger):
    async def async_pre_call_hook(self, user_api_key_dict, cache, data, call_type):
        effort = REASONING_EFFORT.get(data.get("model"))
        if effort:
            extra = data.get("extra_body") or {}
            client = {**(data.get("chat_template_kwargs") or {}), **(extra.pop("chat_template_kwargs", None) or {})}
            # Qwen3.6 is trained to reread its own thinking; without it agents forget their plan and stop closing <think>.
            data["chat_template_kwargs"] = {"reasoning_effort": effort, "preserve_thinking": True, **client}
            # Clients replay thinking as reasoning_content (the name LiteLLM hands out); vLLM only reads "reasoning".
            for message in data.get("messages") or []:
                if isinstance(message, dict) and message.get("role") == "assistant" and message.get("reasoning_content"):
                    message.setdefault("reasoning", message.pop("reasoning_content"))
        return data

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
