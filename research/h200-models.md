# H200 model and context research (single H200-SXM 141 GB, vLLM 0.19.1)

Date: 2026-12-24. Extends `research/models.md` (2026-12-18). Method: HF `config.json`, model cards and the HF API read directly, the Coder-Next tech report, plus web search. **[unverified]** = secondary source, my arithmetic, or an estimate. Benchmarks are vendor-reported and use different harnesses and benchmark versions, so compare within a row only loosely.

## Verdict

**Qwen3.8-27B-FP8 (MTP 3) at its native 262,144 context with `--max-num-seqs 4` beats `coder-next.env` on agent quality by a wide margin. `coder-next.env` is only faster, by about 20% for a single agent.** Do not turn on YaRN by default. Use `h200-qwen38-27b.env` with `max-num-seqs` raised from 3 to 4. It is the existing profile plus one number.

- Measured on this H200 (your numbers): Coder-Next 145 tok/s for 1 agent at 58k. Qwen3.8-27B-MTP 119 tok/s for 1 agent and 81 per agent with 3. Per-agent decode is similar in practice (about 80-145 tok/s), so quality decides.
- Qwen's own cards give Qwen3.8-27B SWE-bench Pro 61.7 and Terminal-Bench 2.1 73.0 (card table, [HF Qwen3.8-27B-FP8](https://huggingface.co/Qwen/Qwen3.8-27B-FP8)). Coder-Next's report gives SWE-bench Verified 70.6-71.3 and Terminal-Bench 2.0 25.8-36.2 ([tech report](https://arxiv.org/abs/2603.00729), [HTML](https://arxiv.org/html/2603.00729)). The benchmark versions differ, so the size of the gap is unproven. The same-version evidence that exists points one way: on Terminal-Bench 2.0, Qwen3.6-27B scores 59.3 ([HF Qwen3.6-27B-FP8](https://huggingface.co/Qwen/Qwen3.6-27B-FP8)). Qwen3.8-27B is the newer model, and its Pro score is 61.7 against 53.5 for 3.6-27B.
- Context: native 262k is where these models were trained and evaluated. All the vendor numbers above were run at 256K. More context than that needs static YaRN, which Qwen warns can hurt shorter prompts (see section 2). Your KV budget is not the limit: the 27B at 4 x 262k needs about 64 GiB of KV.

## 1. Candidates (one H200, vLLM 0.19.1)

Weights are the safetensors totals from the HF API. The FP8 weights have to fit in about 123 GiB with KV room left.

| Model | Total / active | FP8 weights | Fits? | Coding evidence (vendor-reported) | Source |
|---|---|---|---|---|---|
| **Qwen3.8-27B-FP8** (dense, hybrid GDN, MTP) | 27B / 27B | 27.8 GB (25.9 GiB) | Yes, proven live | SWE-bench Pro 61.7, Terminal-Bench 2.1 (Terminus) 73.0, NL2Repo 42.3, DeepSWE 1.1 42.2. **No SWE-bench Verified published.** | [card](https://huggingface.co/Qwen/Qwen3.8-27B-FP8) |
| **Qwen3.6-27B-FP8** | 27B / 27B | about 28 GB | Yes | SWE-bench Verified 77.2, Pro 53.5, Terminal-Bench 2.0 59.3 | [card](https://huggingface.co/Qwen/Qwen3.6-27B-FP8) |
| **Qwen3.6-35B-A3B-FP8** (MoE, MTP) | 35B / 3B | 35.95 GB (33.5 GiB) | Yes | SWE-bench Verified 73.4, Pro 49.5, Terminal-Bench 2.0 51.5 | [card](https://huggingface.co/Qwen/Qwen3.6-35B-A3B-FP8) |
| **Qwen3-Coder-Next-FP8** | 80B / 3B | 79.67 GB (74.2 GiB) | Yes, proven live | SWE-bench Verified 70.6 (SWE-Agent) to 71.3 (OpenHands), Terminal-Bench 2.0 25.8-36.2 depending on harness | [tech report](https://arxiv.org/html/2603.00729) |
| Qwen4-35B-A3B-FP8 (Dec 2026) | 35B / 3B + 20B n-gram embedding | 56.8 GB | Weights fit, **but needs vLLM >= 0.36 nightly** | Only chart images on the card. Secondary sites list DeepSWE 61.8 and Terminal-Bench 4.1 21.2 **[unverified]** | [card](https://huggingface.co/Qwen/Qwen4-35B-A3B-FP8), [vLLM recipe](https://recipes.vllm.ai/Qwen/Qwen4-35B-A3B.md) |
| Qwen3.8-Flash-Next-FP8 | 125B / 6B | 180 GB | **No** (over 141 GB) | DeepSWE 58.7, SWE-bench Pro 62.5, Multilingual 81.0 | [card](https://huggingface.co/Qwen/Qwen3.8-Flash-Next-FP8) |
| Qwen3.8-2.4T-A95B | 2.4T | 2.45 TB | No | | [HF API](https://huggingface.co/api/models/Qwen/Qwen3.8-2.4T-A95B-FP8) |
| Qwen3.5-122B-A10B-FP8 | 122B / 10B | about 122 GB **[unverified]** | Barely, almost no KV | SWE-bench Verified 72.0 (from `models.md`), below the 27B | [HF](https://huggingface.co/Qwen/Qwen3.5-122B-A10B-FP8) |

- There is no Qwen3.8-Coder. Qwen3-Coder-Next is still the only Coder model in the new generation.
- Qwen3.8 open weights are the 27B (dense), Flash-Next (too big) and the 2.4T. Qwen3.8-27B uses the same `Qwen3_5ForConditionalGeneration` architecture as Qwen3.6-27B, so the vLLM 0.19.1 path you already proved is the same one ([config](https://huggingface.co/Qwen/Qwen3.8-27B-FP8/raw/main/config.json)).
- **Qwen4-35B-A3B is the one to watch, not to run now.**
  - Its recipe requires vLLM >= 0.36.0 (nightly wheel or `vllm/vllm-openai:qwen4`), plus new `qwen4` tool and reasoning parsers ([recipe](https://recipes.vllm.ai/Qwen/Qwen4-35B-A3B.md)). This repo pins 0.19.1.
  - Its headline feature is a native NVFP4 KV cache (about 3.6x smaller than BF16). I could not confirm that it helps on Hopper, which lacks native FP4. Mark **[unverified]**.
  - Its native context is 1,048,576, so it is the model that would remove the YaRN question. Revisit when vLLM 0.36 is released.
- Quantization: stay on official FP8. `models.md` already rejected FP8 KV cache (degenerate output in one report) and 4-bit community builds. Nothing here changes that. Not re-tested.

## 2. Context, KV, speed

### Native and extended context

| Model | Native | Official extension | How |
|---|---|---|---|
| Qwen3.8-27B | 262,144 | "extensible up to 1,000,000" | static YaRN, `factor 4.0` (`factor 2.0` for ~524k), via `--hf-overrides` + `VLLM_ALLOW_LONG_MAX_MODEL_LEN=1` ([card](https://huggingface.co/Qwen/Qwen3.8-27B-FP8)) |
| Qwen3.6-27B / 35B-A3B | 262,144 | up to 1,010,000, same recipe | [card](https://huggingface.co/Qwen/Qwen3.6-35B-A3B-FP8) |
| Qwen3-Coder-Next | 262,144 | **None stated.** The card says "262,144 natively" and has no YaRN section ([card](https://huggingface.co/Qwen/Qwen3-Coder-Next-FP8)). Its `config.json` has `rope_scaling: null`. | Running it past 262k is off-label. |
| Qwen4-35B-A3B | 1,048,576 native | n/a | needs vLLM >= 0.36 |

**Quality cost of YaRN: no number exists for these models.**
- Qwen says only that the open frameworks implement *static* YaRN, "potentially impacting performance on shorter texts", and suggests a smaller factor if your usual length is shorter ([card](https://huggingface.co/Qwen/Qwen3.8-27B-FP8)).
- Third-party reports of short-prompt degradation under factor 4 are anecdotal: [sglang #6030](https://github.com/sgl-project/sglang/issues/6030) and [one blog](https://zolotukhin.ai/blog/2026-05-24-static-yarn-buys-qwen3-128k-by-taxing-every-short-prompt/). Both are about Qwen3, not 3.6/3.8.
- I found no RULER or SWE results for 3.6/3.8 beyond 262k. Static YaRN rescales every request, including the 20-60k-token ones your agents mostly send. In these models only 16 of 64 layers (27B) use full attention, so the damage may be smaller than on a dense Qwen3 **[speculation, unverified]**.
- The Qwen3.6 card also says to keep at least 128K context to preserve thinking quality ([card](https://huggingface.co/Qwen/Qwen3.6-35B-A3B-FP8)). The thinking tokens count against context.

### KV bytes per token and what fits

Read from each model's `config.json`. Only full-attention layers grow with context. Gated-DeltaNet layers hold a fixed state per sequence. KV bytes/token = full layers x 2 (K and V) x KV heads x head_dim x 2 B (BF16).

| Model | Full-attn layers / total | KV heads x head_dim | KV per token | Est. attention-KV pool at 0.94 | Tokens that fit | At 262,144 |
|---|---|---|---|---|---|---|
| Qwen3.8-27B (and 3.6-27B) | 16 / 64 | 4 x 256 | **64 KiB** | about 100 GiB | about 1.6M | about 6 seqs |
| Qwen3.6-35B-A3B | 10 / 40 | 2 x 256 | **20 KiB** | about 95 GiB | about 4.9M | about 18 seqs |
| Qwen3-Coder-Next | 12 / 48 | 2 x 256 | **24 KiB** | about 55 GiB (calibrated) | about 2.4M | 9 seqs (measured) |

- Calibration: your measured "598,944 tokens, 9x at 262k" for Coder-Next implies a pool of about 55 GiB. 9 x 262,144 tokens x 24 KiB is about 54 GiB, and 598,944 x (48 layers x 2 KiB) is about 55 GiB. So vLLM's printed token count for these hybrid models counts every layer, not just the attention ones. The "concurrency" line is the usable number.
- The other pools are Coder-Next's pool adjusted for the weight-size difference (+74.2 GiB - weights). **These are estimates [unverified]**; the live log line `GPU KV cache size` / `Maximum concurrency` is the check.
- Qwen3.8-27B at the proposed settings: 4 x 262,144 x 64 KiB = **64 GiB** of KV + 26 GiB weights = 90 GiB, about 30 GiB under the budget before activations and CUDA graphs. It also fits 2 x 524k (YaRN factor 2) or 1 x about 1.0M.
- `--max-model-len` also reserves nothing by itself. The cap that matters is concurrent *used* tokens. With 4 agents you can't exceed the pool, and a request that would is queued or preempted, not an OOM.

### Decode speed on H200

H200 has about 4.8 TB/s of HBM3e ([NVIDIA H200](https://www.nvidia.com/en-us/data-center/h200/), from memory **[unverified]**). Decode is bandwidth-bound, so speed follows active bytes per token.

| Model | Active FP8 bytes | Measured / expected |
|---|---|---|
| Qwen3-Coder-Next | about 3 GB | **145 tok/s, 1 agent at 58k (measured, no MTP)**. Far below the bandwidth ceiling, so it is launch/MoE-bound. |
| Qwen3.8-27B + MTP 3 | about 27 GB | **119 tok/s, 1 agent; 81 per agent with 3 (measured)**. The dense ceiling is about 175 tok/s without MTP, so MTP is doing real work. |
| Qwen3.6-35B-A3B + MTP | about 3 GB | **Not measured.** I'd expect about Coder-Next speed or better **[estimate]**. |
| Qwen4-35B-A3B + MTP | about 3 GB | Not measured; can't run on 0.19.1. |

Prefill: Coder-Next about 16k tok/s (measured). The 27B hybrid is dense, so I'd expect lower **[estimate]**. For 4 agents with 100k+ tool-result turns, check time-to-first-token in the live run.

## 3. Recommendation

**Model: `Qwen/Qwen3.8-27B-FP8`. `MAX_MODEL_LEN=262144`. `--max-num-seqs 4`. MTP with 3 draft tokens (kept).**

Why:
1. Quality. It is the highest-scoring model that runs on your pinned vLLM, with Terminal-Bench 2.1 73.0 and SWE-bench Pro 61.7 against Coder-Next's Terminal-Bench 2.0 25.8-36.2 and Verified about 71. Terminal-Bench 2.1 is a different version, so don't read 73 vs 36 as the real gap. The same-card comparison with 3.6-27B (Pro 61.7 vs 53.5) shows it improving on a model that was already above Coder-Next.
2. Speed. 119 tok/s alone and 81 per agent with 3, measured on this H200 with 58k-token prompts. Coder-Next is about 22% faster for a single agent (145 vs 119). For 3-4 agents that gap probably narrows because MTP and batching help the 27B less as batch grows **[estimate]**.
3. Context. 262,144 is native and fully usable: 64 GiB of KV for 4 agents at full length. Nothing is left on the table that is officially supported without YaRN.
4. Risk. It is the same architecture and the same flags you already ran live, so the only change is `--max-num-seqs`.

**Does it beat `h200-coder-next`?** On quality, yes, I expect clearly (Qwen's own cards, harness-dependent). On speed, no: Coder-Next is about 20% faster solo and has about 1.5x the KV headroom (2.4M vs about 1.6M tokens). If the agents mostly do short edit-test loops and speed matters more than correctness on hard tasks, Coder-Next stays a fine choice. There is **no** profile named `h200-coder-next.env` in the repo (the file is `profiles/coder-next.env`, with `GPUS=RTXPRO6000:1`), so a copy with `GPUS=H200-SXM:1` and `MAX_MODEL_LEN=262144` is what you measured.

### Ready-to-paste profile body (`profiles/h200-qwen38-27b.env`)

Only `--max-num-seqs 3` becomes `4` (and the comment is updated). Everything else is unchanged.

```sh
# One H200 (141 GB HBM3e). Qwen3.8-27B at its full 262k native context, 4 agents:
# ~26 GiB weights + 4 x 262,144 tokens x 64 KiB KV ≈ 64 GiB, well under the ~123 GiB vLLM gets at 0.94.
# Hopper (SM90) makes vLLM 0.19.1 JIT-compile FlashInfer's GDN prefill kernel, which needs nvcc; RunPod's image has none, so
# the Triton kernel is forced. MTP: 3 drafts beat 1 on the PRO 6000.
# Measured 2026-12-19 with 3 seqs: 119 tok/s (1 agent), 81 per agent (3) at 58k prompts. 4 seqs not yet measured.
PROFILE_WARNING='H200 bills about $5.29/h on RunPod on-demand (no spot, no AWS/GCP fallback), about twice the RTX PRO 6000. The $250 monthly budget lasts about 40 hours.'
MODEL_ID=Qwen/Qwen3.8-27B-FP8
GPUS=H200-SXM:1
MAX_MODEL_LEN=262144
TOOL_CALL_PARSER=${TOOL_CALL_PARSER:-qwen3_coder}
VLLM_EXTRA_ARGS="--tool-call-parser $TOOL_CALL_PARSER --reasoning-parser qwen3 --gpu-memory-utilization 0.94 --max-num-seqs 4 --speculative-config {\"method\":\"mtp\",\"num_speculative_tokens\":3} --additional-config {\"gdn_prefill_backend\":\"triton\"}"
HOURLY_EST=6.00
```

### Optional long-context variant (only if an agent really needs more than 262k)

Do not make it the default. Add `VLLM_ALLOW_LONG_MAX_MODEL_LEN=1` to the server environment and append this to `VLLM_EXTRA_ARGS`, with `MAX_MODEL_LEN=524288` and `--max-num-seqs 2`:

```
--hf-overrides {\"text_config\":{\"rope_parameters\":{\"mrope_interleaved\":true,\"mrope_section\":[11,11,10],\"rope_type\":\"yarn\",\"rope_theta\":10000000,\"partial_rotary_factor\":0.25,\"factor\":2.0,\"original_max_position_embeddings\":262144}}}
```

The override JSON is Qwen's own, from the card, with `factor` 2.0 as the card suggests for a ~524k target. 2 x 524,288 x 64 KiB = 64 GiB, the same KV as the default. How `VLLM_ALLOW_LONG_MAX_MODEL_LEN` is passed to the server isn't visible to me (it must reach the vLLM process; check `cluster.yaml`).

### Risks to check in the live run

1. **4 seqs vs 3.** Per-agent decode will drop from 81. Measure it with 4 agents at 58k. If it falls below about 60 tok/s, go back to 3.
2. **Log lines.** Read `GPU KV cache size` and `Maximum concurrency for 262,144 tokens`. The expected concurrency is about 6 or more. If it is under 4, my pool estimate is wrong; lower `--max-model-len` or `--max-num-seqs` until it is at least the number of agents.
3. **MTP acceptance on tool calls.** Tool-call XML is highly predictable, so acceptance should be good, but nobody has measured it here. Look at the `spec_decode` acceptance rate in the vLLM metrics.
4. **Tool parser.** `qwen3_coder` is still the parser and `models.md` already notes a conflicting pair of single-user reports (`qwen3_coder` vs `qwen3_xml`). The 3.8 card's own recommendation was not checked. Run both parsers against OpenCode and Claude Code through LiteLLM before relying on it. `TOOL_CALL_PARSER` is overridable already.
5. **TTFT under 4 agents with 100k+ prompts.** Prefill is slower on a dense 27B than on a 3B-active MoE, and a long prefill from one agent stalls the others' decode unless chunked prefill interleaves it. Watch p95 TTFT, not only tok/s.
6. **Thinking tokens.** `--reasoning-parser qwen3` plus a thinking model spends context and wall time on reasoning. The Qwen4 card says lowering effort can *raise* total task time on multi-turn agent work ([card](https://huggingface.co/Qwen/Qwen4-35B-A3B-FP8)). That is Qwen4's card, not 3.8's, so treat it as a hint.
7. **Prefix caching on hybrid models.** I did not verify it works with GDN layers in 0.19.1. If agent re-prefill on every turn looks slow, that is where to look. Not tested.

### What would change this answer

- If Coder-Next's lower quality shows up as failed tool calls or weak Terminal-Bench-style tasks, the 27B is already the fix, and that matches the cards.
- If you need more than 262k often: Qwen3.6-35B-A3B-FP8 has the most headroom (about 20 KiB/token, estimated 4M+ tokens). It is officially extensible to 1.01M with factor 4 YaRN, and has MTP. Its Verified (73.4) and Terminal-Bench 2.0 (51.5) are below the 3.6-27B's 77.2 and 59.3. That is a different trade, not a free win.
- Qwen4-35B-A3B: re-evaluate when vLLM 0.36 is released. It is 1M-native (no YaRN), 3B active, and has MTP. The repo would need a vLLM bump, a SkyPilot patch recheck, and the `qwen4` parsers.

## What I did not verify

- No live runs. All speeds other than your two measured pairs are estimates.
- KV pool sizes for the 27B and 35B-A3B (scaled from your Coder-Next log, not measured).
- Any YaRN quality number for Qwen3.6/3.8, and whether YaRN works correctly in vLLM 0.19.1 on the hybrid layers.
- Qwen3.8-27B SWE-bench Verified (not published on the card).
- Qwen4 benchmarks (the card's scores are images), H200 behavior with its NVFP4 KV cache, the H200 bandwidth figure.
- That the tool parser `qwen3_coder` is the best one for Qwen3.8.
