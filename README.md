# portable-cluster

> **Agent setup prompt:** `Set up this repo by following README.md "One-time setup" in order. Do every step you can yourself, including installs, the secrets file, generated keys, the SkyPilot patch, ./scripts/check-prereqs.sh and ./gateway/install.sh. Stop and ask me only for what you cannot do: TS_AUTHKEY, HF_TOKEN, the RunPod API key, the tailnet ACL change, and sky check gcp. Never print secret values. Do not run ./pc up, because it bills. When done, list any failed checks, then give me the exact copy-paste commands, including any environment variables they need, to start a session and use it from the agent harness you are running in, from clients/README.md.`

Run a Qwen coding model on a single cloud GPU and use it from coding agents on your Mac. SkyPilot tries RunPod, AWS, and GCP in that order for spot capacity, then tries on-demand in the same order. A local LiteLLM gateway serves the `qwen` model alias over the OpenAI and Anthropic APIs at `http://127.0.0.1:4000`. The gateway reaches vLLM at `http://pc-gpu:8000/v1` over Tailscale. The cluster has no public inference port.

## Prerequisites

- A Mac with the `tailscale` CLI, connected to a tailnet with MagicDNS enabled.
- Bash, `curl`, `jq`, SkyPilot with provider support, and either `uv` or `pipx` to install LiteLLM.
- Existing AWS and GCP CLI credentials for those providers, plus a RunPod API key to use RunPod.

## One-time setup

1. Have a tailnet administrator merge [tailscale/acl-snippet.hujson](tailscale/acl-snippet.hujson) into the tailnet policy. The snippet lets your own devices (`autogroup:member`) reach that tag on TCP port 8000. Make sure no rule grants `tag:portable-cluster` (or `*`) as a source, so a leaked auth key cannot reach your other devices. Without this rule the Mac cannot even see the GPU node: `pc up` still succeeds, but warns that `http://pc-gpu:8000` is unreachable and prints an `ssh -N -L 8000:127.0.0.1:8000 pc` stopgap. Generate a reusable, ephemeral auth key tagged `tag:portable-cluster` so successive GPU nodes can join as `pc-gpu`. If your tailnet requires device approval, use a pre-approved key.
2. From the repository root, copy the secrets template into your user config directory.

   ```sh
   mkdir -p "$HOME/.config/portable-cluster"
   (umask 077 && cp -n env.example "$HOME/.config/portable-cluster/env")
   chmod 600 "$HOME/.config/portable-cluster/env"
   ```

   Fill in `~/.config/portable-cluster/env` with one shell-compatible `KEY=VALUE` assignment per line. Run `openssl rand -hex 32` twice for distinct `VLLM_API_KEY` and `LITELLM_MASTER_KEY` values, and prefix the LiteLLM key with `sk-`. Set `TS_AUTHKEY` to the Tailscale key and `HF_TOKEN` to a Hugging Face token for model downloads. Keep the real values out of the repository.
3. For RunPod, install SkyPilot with `uv tool install --python 3.12 'skypilot[runpod,aws,gcp]' --with 'botocore[crt]'` (AWS needs `botocore[crt]`), then create `~/.runpod/config.toml` (mode 600) containing `[default]` and `api_key = "<your RunPod API key>"`, and confirm with `sky check runpod`. SkyPilot 0.15.0 never sees RunPod pods as ready (its pod list lacks the SSH port), so apply `patches/skypilot-0.15.0-runpod-ssh-port.patch` to the installed package: `patch -N -d "$(dirname "$(readlink -f ~/.local/bin/sky)")/../lib/python3.12/site-packages" -p1 < patches/skypilot-0.15.0-runpod-ssh-port.patch`, then `sky api stop && sky api start`. Reapply after any SkyPilot reinstall or upgrade. For GCP, run `sky check gcp` once yourself to enable GCP in SkyPilot. This command can enable Google Cloud APIs.
4. Run `./scripts/check-prereqs.sh` to check the secrets file, RunPod and AWS credentials, AWS and GCP GPU quotas, and Tailscale connectivity. Set `AWS_REGION` to check a different AWS region. AWS currently has a 0 vCPU G/P quota and needs a quota increase in the target region before it can launch GPU instances. The script reports results and prints manual setup instructions.
5. Run `./gateway/install.sh` as your Mac user. It installs LiteLLM and loads the `com.portable-cluster.litellm` launch agent. The service reads its configuration and its `portable_cluster_down.py` hook from this checkout. Rerun the installer if you move the checkout or change either API key, and once after pulling the change that moved the hook into the checkout (older installs load a stale copy from `~/.config/portable-cluster`).

## Daily use

Run these commands from the repository root. `pc up` provisions billable GPU capacity.

| Command | What it does |
| --- | --- |
| `./pc up` | Starts the default profile and waits for vLLM to become ready. |
| `./pc up qwen38-27b` | Starts a session with the specified profile. |
| `./pc status` | Shows cluster state, profile, uptime, and estimated spend. |
| `./pc logs` | Streams the SkyPilot job logs. |
| `./pc down` | Logs the node out of Tailscale and tears down the cluster. |

To change models, run `./pc down` before starting the new profile. Manual teardown and normal job exit log the node out of Tailscale, freeing `pc-gpu` for the next launch.

| Profile | Hugging Face model | GPU | Context limit |
| --- | --- | --- | --- |
| `coder-next` (~$2.49/h, half the H200's price) | `Qwen/Qwen3-Coder-Next-FP8` | 1 × RTX PRO 6000 Blackwell (96 GB) | 65,536 tokens |
| `qwen36-27b-pro6000` | `Qwen/Qwen3.6-27B-FP8` | 1 × RTX PRO 6000 Blackwell (96 GB) | 131,072 tokens |
| `qwen38-27b` | `Qwen/Qwen3.8-27B-FP8` | 1 × RTX PRO 6000 Blackwell (96 GB) | 131,072 tokens |
| `h200-qwen38-27b` (default; ~$5.29/h, RunPod on-demand only) | `Qwen/Qwen3.8-27B-FP8` | 1 × H200 (141 GB) | 262,144 tokens |
| `h200-coder-next` (~$5.29/h, RunPod on-demand only) | `Qwen/Qwen3-Coder-Next-FP8` | 1 × H200 (141 GB) | 262,144 tokens |
| `h200-qwen36-35b-a3b` (~$5.29/h, RunPod on-demand only) | `Qwen/Qwen3.6-35B-A3B-FP8` | 1 × H200 (141 GB) | 262,144 tokens (OpenCode compacts against 200,000) |
| `h200-qwen36-35b-a3b-1m` (~$5.29/h, RunPod on-demand only; YaRN factor 4, which may cost quality at every prompt length) | `Qwen/Qwen3.6-35B-A3B-FP8` | 1 × H200 (141 GB) | 1,010,000 tokens |

## Kill switches and budget

- The watchdog ends the serving job after two hours without queued, running, or newly completed vLLM requests. SkyPilot deletes the cluster after about one minute of cluster idleness. An open SSH session can delay autodown.
- The watchdog and the vLLM timeout each end the job after eight hours so SkyPilot can delete the cluster. Where OS shutdown is available, setup schedules an eight-hour backstop for a hung setup. Serving startup moves that timer to 8 hours and 20 minutes from the start of the run, giving SkyPilot time to delete the cluster first.
- `./pc up` refuses new launches when the estimated spend for cluster `pc` reaches $250 in the current UTC month. The estimate uses session times and profile rates from `~/.config/portable-cluster/ledger.json`. SkyPilot's cost report can record when it noticed the teardown, so `pc` clamps that stop time to the range from session start through eight hours plus one hour of slack. If a successful report has no matching stop time, `pc` uses the earlier of the current time and eight hours after session start. If `pc up` or `pc down` cannot read the cost report when closing a session, it refuses to record a stop time and asks you to retry. `pc down` performs teardown before this check. Provider charges can exceed $250 during a running session.

## Client setup

Clients use model `qwen` (or `qwen-plan` for planning and `qwen-medium`: the same served model with `reasoning_effort` `xhigh` or `medium` instead of `low`, which only Qwen3.8 profiles act on) and authenticate with `LITELLM_MASTER_KEY`. The alias alone picks the effort: the gateway drops a client's own top-level `reasoning_effort` or `thinking` (an opencode variant, an Anthropic thinking budget), because Qwen3.8's template rejects OpenAI's `high`. The local gateway serves OpenAI Chat Completions at `/v1/chat/completions` and Anthropic Messages at `/v1/messages`. On both, the gateway passes any earlier thinking a client replays on to vLLM, and sets `preserve_thinking` on every request, for every profile. Qwen3.6 then keeps its earlier reasoning in view, which its template drops by default; Qwen3.8's template already keeps it by default; Coder-Next has no thinking and ignores both. Replayed thinking counts against the context window. The setting is the same on every request because changing it mid-conversation on Qwen3.6 re-renders every past answer and forces a full prefill. On Qwen3.6, a client that does not replay thinking gets an empty `<think>` block before each past answer; it can send `chat_template_kwargs: {"preserve_thinking": false}` to turn that off. See the setup instructions for opencode, Zed, Continue, Aider, and Claude Code-style tools in [clients/README.md](clients/README.md).

## Troubleshooting

- **Cluster down.** If LiteLLM returns HTTP 503 with `cluster down, run pc up`, it cannot connect to vLLM. Check `./pc status`. Start a session with `./pc up` if the cluster is down, or check `./pc logs` if it is still starting. If the GPU is up, check the Mac's Tailscale connection and MagicDNS.
- **Spot preemption.** In-flight requests are lost if the provider reclaims the GPU. Check `./pc status`. If the node is gone but SkyPilot still lists cluster `pc`, run `./pc down` before starting it again. Retry the interrupted agent request once the endpoint is ready.
- **GPU quotas.** Check the provider and region diagnostics from the prerequisites script. AWS and GCP GPU quota increases can take days on new accounts. RunPod may have capacity while you wait: `PC_INFRA=runpod pc up <profile>` pins the launch to RunPod (spot first, then on-demand).
- **`pc-gpu` hostname collision.** The node joins the tailnet only when serving starts (in the job's run section, so a failed setup never claims the name) and logs out when the job ends, but spot preemption or a pod deleted from the console can skip logout and leave an old `pc-gpu` entry. If the new node appears as `pc-gpu-1`, check the Tailscale Machines page. Wait for the offline ephemeral node to expire, or have a tailnet administrator remove the stale entry. Recreate the cluster if needed and check that the active node answers as `pc-gpu` before retrying.

## Known risks

- Measured on 2026-12-18 (RunPod CA, RTX PRO 6000 Blackwell, on-demand $2.49/h, coder-next): 11–15 minutes from `pc up` to a healthy endpoint (vLLM install, 80 GB download, ~2 min engine warm-up and compile), and the first request after boot can take ~40 s; three concurrent 600-token completions in 6.6 s, about 270 tok/s aggregate and 90 tok/s per agent; KV cache 99k tokens, 5.8 requests at the full 65,536 context. Tool calls parse with `qwen3_coder`. `HOURLY_EST` stays at the conservative $4.50, so the ledger over-counts RunPod spend.
- Measured on 2026-12-19 (RunPod CA, RTX PRO 6000, `qwen38-27b` with MTP): 16 minutes from `pc up` to healthy; KV cache 209,600 tokens. MTP accepts about 70% of draft tokens. With short prompts, 84 tok/s per agent across three agents; with 65k-token prompts, 38 tok/s for one agent and 29 per agent for three. With 58k-token prompts, Coder-Next on the same card measured 132 tok/s for one agent and 65 per agent for three, so Coder-Next is the model for both cards. One MTP draft token instead of three was slower everywhere. `h200-qwen38-27b` (MTP, Triton GDN kernel) measured 119 and 81 tok/s with the same prompts, at about twice the price.
- Measured on 2026-12-19 (RunPod CA, H200, `h200-coder-next`, 4x the context of `coder-next`): 10–12 minutes to healthy; KV cache 598,944 tokens, so four 240k-token requests run at once with no preemption. With 58k-token prompts, 145 tok/s for one agent; a 250k prompt takes 15.6 s to the first token, and prefill runs about 16k tok/s one request at a time, so four simultaneous 240k prompts wait up to a minute. It bills about twice the RTX PRO 6000; `pc up coder-next` is the cheaper 65k option.
- Three 128k-token contexts are tight for Coder-Next on a 96 GB GPU. The sizing estimate is about 64k–100k tokens per agent, and `coder-next` caps each request at 65,536 tokens; `h200-coder-next` gives 262,144.
