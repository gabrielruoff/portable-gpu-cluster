# Client connectivity and lifecycle: on-demand Qwen coding endpoint

Researched 2026-12-18. Web-search snippets only; I did not open the full pages. Anything marked **[unverified]** is from memory or from a single vendor page. Nothing was created or spent.

## Recommendation

1. **Give every harness one URL on the Mac: `http://127.0.0.1:8000/v1`.**
   - Per-session `ssh -N -L 8000:localhost:8000 <cluster>` forwards it to the GPU VM. SkyPilot already writes the SSH config entry. Ending the forward closes it again.
   - No public exposure, no DNS, no Tailscale funnel. Auth is SSH key plus a vLLM `--api-key`.
   - If the harnesses also run on other machines, replace the forward with Tailscale. Join the VM with an auth key, then `tailscale serve --bg` for HTTPS on `<name>.<tailnet>.ts.net`. Tailnet-only is the default; avoid `funnel`.
2. **Add LiteLLM on the Mac (`127.0.0.1:4000`) only if you need it.**
   - Claude-Code-style harnesses need the Anthropic Messages API (`/v1/messages`).
   - Codex needs the Responses API if vLLM's `/v1/responses` is not enough **[unverified]**.
   - It also keeps real keys off the clients. If you add it, the stable URL becomes `:4000`.
3. **Lifecycle tool: SkyPilot.** It reads your existing aws and gcloud credentials, so it needs about one YAML and three shell aliases.
   - `sky launch -i 5 --down` handles teardown. The task's `run:` starts vLLM plus a ~15-line idle watchdog that exits when requests stop. When the job exits, the cluster idles and autodown fires.
   - The hard cap is `timeout <N>h` around the job, plus `shutdown -h +<N>` in setup as a backstop independent of SkyPilot.
4. **Alternative with the least custom code for cost caps: dstack.** It has `max_duration`, `idle_duration` and `max_price` built in. See the table.

| Piece | Choice | Why | Cost / tradeoff |
|---|---|---|---|
| Stable URL | SSH `-L` to `127.0.0.1:8000` | Zero infra, private, survives teardown because the URL is local | Per-machine, and the forward must be re-opened after each `up` |
| Stable URL (multi-device) | Tailscale + `serve` | Real hostname, tailnet-only ACLs | Needs an auth key and tag on the VM. Old node names can linger (see below) |
| Stable URL (public) | Cloudflare named tunnel | Works with no VPN client | Public hostname, needs Access/service tokens. Overkill here |
| Protocol shim | LiteLLM on the Mac | Anthropic/Responses/Chat translation, one key | One more process. Error text when the backend is down is generic |
| Lifecycle | SkyPilot | `sky launch -i N --down`, spot, region failover, uses aws/gcloud creds | No native request-aware idle or max-runtime. You add a watchdog and `timeout` |
| Lifecycle | dstack | `max_duration`, `max_price`, `idle_duration`, `utilization_policy` in the YAML | Needs a dstack server (can be local). Idle is GPU utilization, not requests **[unverified]** |
| Lifecycle | Raw `aws ec2 run-instances` | `--instance-initiated-shutdown-behavior terminate` plus `shutdown -h +N` gives an OS-level hard cap | You write the AMI/user-data and cleanup yourself. About 60 lines of bash |
| Terraform | Skip | Heavier state for a one-VM, on-demand job | Only worth it for a shared team cluster |

## Model and server (the harnesses' tool-calling requirements)

- **Server:** vLLM serving Qwen3-Coder-30B-A3B-Instruct.
  - A community guide says one H100/H200 fits it in BF16 (~60 GB weights), with FP8 also listed ([vLLM Ascend tutorial](https://docs.vllm.ai/projects/ascend/en/latest/tutorials/models/Qwen3-Coder-30B-A3B.html), [model card](https://huggingface.co/Qwen/Qwen3-Coder-30B-A3B-Instruct)).
  - Native context is 262,144 tokens. For 3 concurrent agents, cap `--max-model-len` at 64k–128k **[my sizing; no H100 concurrency benchmark found]**.
- **Tool calling must be switched on:**
  ```
  vllm serve Qwen/Qwen3-Coder-30B-A3B-Instruct --enable-auto-tool-choice --tool-call-parser qwen3_coder --api-key $KEY --max-num-seqs 8
  ```
  Without the parser, the model emits tool-call text that vLLM won't turn into `tool_calls`. Using `hermes` instead produces a 400 ([vLLM recipe for the 480B variant](https://docs.vllm.ai/projects/recipes/en/stable/Qwen/Qwen3-Coder-480B-A35B.html), [NVIDIA forum report](https://forums.developer.nvidia.com/t/vllm-returns-400-error-for-tool-choice-auto-when-called-from-openclaw-qwen3-5-35b-on-nvidia-spark-gb10/362784)). The parser emits XML-style calls, which some clients handle worse **[forum anecdote]**.
- **Qwen3-Coder-Next:** nothing found, so its status and specs are **[unverified]**.
- **GPU quota:** new AWS accounts often have 0 vCPU quota for G/P instances, and GCP has a similar GPU quota. Request quota first, since it can take days **[from experience, unverified here]**.

## Per-client configuration

All examples assume base URL `http://127.0.0.1:8000/v1` (or `:4000/v1` via LiteLLM), a key in `$QWEN_KEY`, and model name `qwen3-coder`.

### opencode
File: `~/.config/opencode/opencode.json`, or `opencode.json` in the project ([providers docs](https://opencode.ai/docs/en/providers/)).
```json
{
  "$schema": "https://opencode.ai/config.json",
  "provider": {
    "qwen": {
      "npm": "@ai-sdk/openai-compatible",
      "name": "Qwen cloud",
      "options": { "baseURL": "http://127.0.0.1:8000/v1", "apiKey": "{env:QWEN_KEY}" },
      "models": { "qwen3-coder": { "name": "Qwen3 Coder" } }
    }
  },
  "model": "qwen/qwen3-coder"
}
```
- Chat Completions only through this package.
- The model key must match the served model name ([DEV guide](https://dev.to/tobrun_vannuland_70632c7/configure-local-llm-with-opencode-1gdb)).
- The v2 docs use a different schema (`providers`, `package`, `settings.baseURL`) ([v2 docs](https://opencode.ai/v2/docs/providers/)). Check your installed version.

### Zed
`settings.json` ([Zed API-access docs](https://zed.dev/docs/ai/use-api-access)):
```json
"language_models": {
  "openai_compatible": {
    "Qwen Cloud": {
      "api_url": "http://127.0.0.1:8000/v1",
      "available_models": [{
        "name": "qwen3-coder", "max_tokens": 65536, "max_output_tokens": 8192,
        "capabilities": { "tools": true, "images": false, "parallel_tool_calls": false, "prompt_cache_key": false }
      }]
    }
  }
}
```
- Per-model `capabilities` came in via [Zed PR #36370](https://git.secluded.site/zed/commit/61ce07a91b06f3edf58d5fb7f76cdc1e79b6ae76).
- Setting `tools: true` for a backend without tool calling makes requests fail ([Merge guide](https://docs.merge.dev/merge-gateway/coding-agents/zed)).
- One vendor says all four capability fields are required and malformed entries are silently dropped ([orq.ai](https://docs.orq.ai/docs/integrations/code-assistants/zed)) **[unverified]**.
- The API key comes from an env var derived from the provider name, probably `QWEN_CLOUD_API_KEY`, or from the UI keychain entry **[exact name unverified]**.
- A `chat_completions: false` flag to switch to Responses appears only in third-party guides **[unverified]**.

### Continue
`~/.continue/config.yaml` (YAML supersedes JSON) ([OpenAI provider doc](https://docs.continue.dev/customize/model-providers/top-level/openai), [reference](https://docs.continue.dev/reference)):
```yaml
models:
  - name: Qwen3 Coder
    provider: openai
    model: qwen3-coder
    apiBase: http://127.0.0.1:8000/v1
    apiKey: ${{ secrets.QWEN_KEY }}
    roles: [chat, edit, apply]
    capabilities: [tool_use]
```
- `capabilities: [tool_use]` appears in third-party examples only **[unverified]**.
- There are `useResponsesApi` and `useLegacyCompletionsEndpoint` per-model toggles.
- Autocomplete is a poor fit for a cold-start endpoint.

### Cline and Roo Code
UI-only: pick the "OpenAI Compatible" provider, then set Base URL, API key and Model ID ([Cline](https://docs.cline.bot/provider-config/openai-compatible), [Roo](https://docs.roocode.com/providers/openai-compatible)).
- Set the context window and max output tokens in the advanced section.
- I found no documented native-tool-calling toggle for this provider **[unverified]**.
- Both fall back to XML-in-prompt tool use if native calls aren't used, so they tolerate a missing server parser better than other clients **[from memory]**.

### Aider
Env vars plus an `openai/` prefix ([Aider OpenAI-compatible doc](https://aider.chat/docs/llms/openai-compat.html)):
```
export OPENAI_API_BASE=http://127.0.0.1:8000/v1 OPENAI_API_KEY=$QWEN_KEY
aider --model openai/qwen3-coder
```
- The same settings can live in `.aider.conf.yml` (`openai-api-base`, `model`). Keep the key in the environment.
- Aider uses edit-format prompts, not tool calls, so it works without the vLLM parser.
- Set `edit_format` in `.aider.model.settings.yml` if edits get rejected.

### Claude-Code-style harnesses
Claude Code speaks Anthropic Messages, so it needs LiteLLM in front ([LiteLLM docs](https://docs.litellm.ai/docs/proxy/client_setup/claude_code), [Anthropic gateway doc](https://code.claude.com/docs/en/llm-gateway)).
```yaml
# litellm config.yaml
model_list:
  - model_name: qwen3-coder
    litellm_params: { model: openai/qwen3-coder, api_base: http://127.0.0.1:8000/v1, api_key: os.environ/QWEN_KEY }
```
```
ANTHROPIC_BASE_URL=http://127.0.0.1:4000 ANTHROPIC_AUTH_TOKEN=<litellm key> ANTHROPIC_MODEL=qwen3-coder claude
```
- Set `CLAUDE_CODE_ENABLE_GATEWAY_MODEL_DISCOVERY=1` to see the model in `/model` (per the LiteLLM/Anthropic docs).
- Quality of a 30B-A3B model under Claude Code's prompts and tools is untested here.
- vLLM may now serve `/v1/messages` natively, which would remove LiteLLM **[unverified]**.

### Codex CLI
`~/.codex/config.toml` ([advanced config](https://developers.openai.com/codex/config-advanced), [sample](https://developers.openai.com/codex/config-sample)):
```toml
model = "qwen3-coder"
model_provider = "qwen"
[model_providers.qwen]
name = "Qwen cloud"
base_url = "http://127.0.0.1:8000/v1"
env_key = "QWEN_KEY"
wire_api = "responses"
```
- **Responses API is required.** The `chat` wire API was deprecated and reported scheduled for removal ([jan#7413](https://github.com/janhq/jan/issues/7413)). Treat `chat` as gone.
- Reserved provider IDs (`openai`, `ollama`, `lmstudio`) can't be reused.
- Check that your vLLM version serves `/v1/responses`, or route Codex through LiteLLM's Responses support ([LiteLLM tutorial](https://docs.litellm.ai/docs/tutorials/claude_responses_api)) **[both unverified]**.

## One stable URL: options and what clients see when the cluster is down

| Option | Down behavior | Notes |
|---|---|---|
| SSH `-L 8000` | Connection refused instantly after the forward ends | Fast, unambiguous failure. Best default |
| LiteLLM on Mac `:4000` | The proxy is up and returns an error for the backend connection failure | Message is generic. Fallbacks/cooldown exist ([LiteLLM reliability](https://docs.litellm.ai/docs/proxy/reliability)) but the 503 handling details are **[unverified]**. You could add a fallback to a cheap hosted model |
| Tailscale `serve` | Offline node: timeout (slow). Ephemeral node removed: DNS NXDOMAIN | `serve` is tailnet-only, `funnel` is public ([Serve](https://tailscale.com/docs/features/tailscale-serve), [Funnel](https://tailscale.com/docs/features/tailscale-funnel)). Needs MagicDNS and HTTPS certs enabled |
| Cloudflare named tunnel | 502 when the origin is down, 1033 when the connector is gone ([troubleshooting](https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/troubleshoot-tunnels/common-errors)) | Quick tunnels have a 200 in-flight cap and no SSE, so they are unusable for streaming agents |
| Fixed DNS to an elastic IP | Timeout or refused | Exposes the port publicly and costs money while idle. Skip |

- **Tailscale re-join:**
  - Use a tagged auth key and the same `--hostname` every time ([ephemeral nodes](https://tailscale.com/docs/features/ephemeral-nodes), [`tailscale up`](https://tailscale.com/docs/reference/tailscale-cli/up)).
  - Ephemeral keys remove the node after it goes offline, so the name frees up. The removal delay is **[unverified]**.
  - A non-ephemeral node that lingers makes the next one register as `name-1`.
- **Auto-wake** (a stub on :8000 that runs `up` on the first request) would hide teardown from clients, but it's custom code and a cold start of several minutes would time out clients. Skip it. Make `status` and `up` explicit.
- **SkyServe scale-to-zero** exists ([autoscaling docs](https://docs.skypilot.co/en/stable/serving/autoscaling.html)). The docs say clients need retry logic for cold starts. Whether its controller VM stays running and billed is **not stated** in what I found. I don't recommend it.

## Auth

- vLLM `--api-key` (a bearer token) is the minimum. Put the same key in the clients via env var.
- With SSH `-L` or tailnet-only serving, the network is the real boundary. Bind vLLM to `127.0.0.1`, not `0.0.0.0`.
- Never expose the port in the VM's security group.
- With LiteLLM, use per-harness virtual keys so you can revoke one without touching the others.

## CLI design: `up / down / status`

A single ~60-line shell script, `qwenctl`:

- **`up`**
  1. `sky launch -c qwen -i 5 --down qwen.yaml`
  2. Wait for `/v1/models` to answer through the forward.
  3. `ssh -f -N -L 8000:localhost:8000 qwen`.
  4. Print the URL.
  - Note: `-i N` takes minutes ([autostop docs](https://docs.skypilot.co/en/stable/reference/auto-stop.html)). I believe `--down` makes it terminate rather than stop. Check `sky launch --help` for the exact flag.
- **`down`:** kill the forward, then `sky down -y qwen`.
- **`status`:** `sky status qwen`, plus a curl to `/v1/models` and the idle countdown. Add `sky cost-report` for spend **[command from memory, unverified]**.
- **Idle shutdown (request-aware):**
  - SkyPilot's idle means no running jobs and no SSH sessions, so a server running as a job never idles. The default is `wait_for: jobs_and_ssh`; `none` ignores jobs and enforces a hard limit ([docs](https://docs.skypilot.co/en/stable/reference/auto-stop.html)).
  - Put the watchdog in the task's `run:`. Start vLLM in the background, then loop every 30s. If the `vllm:request_success_total` counter on `/metrics` hasn't changed and `vllm:num_requests_running` is 0 for N minutes, `kill` vLLM and exit **[metric names from memory, verify against your vLLM version]**.
  - The job ends, the cluster goes idle, and `-i 1 --down` tears it down. The SSH forward must be ended (or `wait_for: jobs`) or the open session keeps it alive. Ending the forward in `down`, and using `wait_for: jobs`, avoids that.
- **Hard cost cap / max runtime:**
  - Wrap `run:` in `timeout 4h`. The same watchdog loop enforces it.
  - Add an OS-level dead-man's switch in `setup:` with `sudo shutdown -h +300`. It still works if SkyPilot or your Mac is gone.
  - On AWS, a stopped GPU instance stops compute billing, but EBS still bills. Use autodown, not autostop.
  - GCE has a native max-run-duration with delete-on-expiry **[unverified]**.
  - Neither SkyPilot nor AWS Budgets enforces a dollar cap by itself. Budgets alerts only **[general knowledge]**. dstack's `max_price` caps the hourly rate and `max_duration` caps runtime ([service reference](https://dstack.ai/docs/reference/dstack.yml/service)).
- **Spot** saves money but can vanish mid-session. For agents, the lost KV cache and dropped connections are painful. Default to on-demand.

## dstack vs SkyPilot, in short

- dstack gives the hard cap (`max_duration`, `max_price`) and idle-instance timeout (`idle_duration`) as config ([fleets](https://dstack.ai/docs/concepts/fleets/)). `utilization_policy` exists but its fields weren't visible in the search **[unverified]**. Services support scaling ([services](https://dstack.ai/docs/concepts/services/)), but I couldn't confirm scale-to-zero **[unverified]**.
- SkyPilot is better when you want to reuse aws/gcloud auth and region failover with no server to run. Its gap is the max-runtime and request-aware idle, which the watchdog above fills.
- I haven't compared GPU availability or prices across providers. Check these before deciding.

## Not verified

- Qwen3-Coder-Next details.
- H100 throughput for 3 concurrent agents.
- vLLM `/v1/responses` and `/v1/messages` support in the version you'll run.
- Exact Zed env-var name and whether `capabilities` fields are all required.
- Tailscale ephemeral-node removal timing.
- SkyServe controller billing.
- dstack scale-to-zero and `utilization_policy` fields.
- GCE max-run-duration.
