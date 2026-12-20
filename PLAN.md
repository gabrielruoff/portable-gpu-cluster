# Plan: portable-cluster, an on-demand Qwen GPU endpoint for local agent harnesses

## Decisions (from review)
- Model: Qwen3-Coder-Next FP8 by default. A `MODEL=` profile switches to Qwen3.6-27B or Qwen3.6-35B-A3B, and the GPU follows the model (96GB for Coder-Next, 48GB for the others).
- Provider: SkyPilot across RunPod, AWS and GCP, picking the cheapest available with spot first and on-demand as fallback. It uses the existing aws and gcloud logins plus a RunPod API key.
- Budget: $250/mo hard cap and 8h per session. Idle sessions shut down after two hours.
- Access: LiteLLM always running on the Mac at http://127.0.0.1:4000/v1, reaching the GPU over Tailscale. vLLM keeps an API key and is never public.

## Architecture
- `cluster.yaml` (SkyPilot task): 1 GPU, image with vLLM. Setup joins Tailscale with an ephemeral, tagged auth key. Run starts `vllm serve` with `--tool-call-parser qwen3_coder`, `--enable-auto-tool-choice`, prefix caching, and max-model-len set per model profile.
- Weights: download from Hugging Face with hf_transfer on each boot. If boot takes more than about 5 min, add a Cloudflare R2 cache (no egress fees, works across clouds).
- `pc` CLI (one bash script, about 150 lines):
  - `pc up [model]` checks the monthly ledger, runs `sky launch -i 1 --down`, waits for /health, then points LiteLLM at the node.
  - `pc down`, `pc status` (state, model, uptime, $ this session and this month), `pc logs`.
- Kill switches, layered: SkyPilot autodown after 1 min idle; a request-aware watchdog that ends the job after two hours without vLLM requests; `timeout 8h`; and an OS `shutdown -h +480` as a backstop.
- Spend ledger: a local JSON of session start/stop × hourly price, checked against `sky cost-report`. `pc up` refuses to start past $250.
- LiteLLM on the Mac runs as a launchd agent. It serves OpenAI and Anthropic APIs under one model alias, `qwen`, and returns a clear "cluster down, run pc up" error when the GPU is off.
- `clients/`: tested config snippets for opencode, Zed, Continue, Aider and Claude-Code-style tools, all pointing at :4000.

## Stages (each: sonnet implementer, then opus reviewer)
1. Prerequisites: check the SkyPilot install and `sky check` for all three clouds; check AWS/GCP GPU quotas and file increase requests; create the Tailscale tag/ACL and auth key. (Asks you before requesting quotas.)
2. cluster.yaml plus a vLLM launch for Coder-Next. First paid test, about $5: measure boot time and 3-agent throughput, and try both the qwen3_coder and qwen3_xml parsers.
3. `pc` CLI, ledger and kill switches, with a test that idle and max-runtime shutdown actually fire.
4. LiteLLM gateway, launchd service and the cluster-down error path.
5. Client configs plus an end-to-end run of 3 concurrent opencode agents on a real repo.
6. Model profiles (27B, 35B-A3B), plus a README.

## Risks / unverified
- All prices and boot times come from search snippets; stage 2 measures them.
- With 3×128k context, Coder-Next on a 96GB card is tight; plan on about 64–100k per agent.
- Spot preemption mid-session: SkyPilot relaunches, but agents lose their in-flight request.
- New-account GPU quotas can take days. RunPod covers that gap.
