# Models & serving research: on-demand Qwen coding endpoint (≥3 concurrent agents)

Date: 2026-12-18. Method: web search only (no page fetches, no cloud resources created). Anything marked **[unverified]** is a snippet from a secondary source, my arithmetic, or memory. Benchmark numbers are mostly from aggregators and blogs, not the model cards. Check the HF cards before committing.

## Recommendation (short)

**Start with Qwen3-Coder-Next FP8 on one 96 GB RTX PRO 6000 Blackwell (AWS `g7e.2xlarge` ≈ $3.36/h, or GCP `g4-standard-48` ≈ $4.50/h), served by vLLM with `--tool-call-parser qwen3_coder`.**

- It is a purpose-built agentic coder: 80B total, 3B active, Apache 2.0, 256K native context.
- Weights are ~77 GiB in FP8, so they fit one 96 GB card. Only 12 of its 48 layers keep a growing KV cache, so 3 agents × 64–128k fit in what's left.
- Public benchmarks show ~1,000 tok/s aggregate at 32 concurrent users on this card, so 3 agents should not be throughput-limited.
- It is one GPU, one instance, no tensor parallelism, so spin-up and tear-down are simple.

**Fallback / quality alternative: Qwen3.6-27B FP8** (dense, newer, higher published SWE-bench Verified: 77.2). It is ~28 GB of weights, so it fits a 48 GB L40S (`g6e.xlarge`, ≈ $1.86/h), but it is slower per token because it is dense. Test it against Coder-Next on your own repos.

Do not use the Mac, llama.cpp, or AWQ/GGUF builds for the multi-agent case (reasons below).

### Tradeoff table

| | A. Coder-Next FP8 · 1×RTX PRO 6000 96GB | B. Qwen3.6-27B FP8 · 1×L40S 48GB | C. Coder-Next FP8 or Qwen3.5-122B-A10B · 2×RTX PRO 6000 (192GB) |
|---|---|---|---|
| Instance | AWS g7e.2xlarge / GCP g4-standard-48 | AWS g6e.xlarge (L40S) | AWS g7e.12xlarge **[unverified size/price]** |
| ~$/h on-demand | 3.36 AWS / 4.50 GCP (spot ≈ 0.9–1.4 AWS / 2.25 GCP) | ~1.86 | ~2× A **[unverified]** |
| Model quality (SWE-bench Verified, vendor-reported) | 70.6 (SWE-Agent) to 74.2 (best scaffold) | 77.2 | 122B-A10B: 72.0 |
| Active params | 3B | 27B (dense) | 3B / 10B |
| Per-agent speed with 3 agents | High (3B active) **[estimate]** | Medium: dense, bandwidth-bound; MTP helps **[estimate]** | High |
| Context headroom at 3 agents | 3×64k comfortable, 3×128k tight | Likely OK; KV size unverified | Large |
| Risk | KV headroom is thin at 128k; tool-parser quirks | Tool-call and thinking-mode quirks; slow decode | Most spend; TP2 on PCIe cards is untested by me |
| Complexity | Lowest | Low | Medium |

All three can sit behind Tailscale with no public ports.

---

## 1. Current Qwen coding/agentic models

| Model | Total / active | Context | SWE-bench Verified | License | Notes |
|---|---|---|---|---|---|
| **Qwen3-Coder-Next** (Feb 2026) | 80B / 3B MoE, hybrid Gated-DeltaNet + attention | 262,144 native | 70.6 (SWE-Agent), 74.2 (best scaffold); SWE-bench Pro 44.3; Multilingual 63.7. One source lists 42.8, which looks like an outlier. | Apache 2.0 | The purpose-built agentic coder. Tech report: arXiv 2603.00729 (not opened). |
| **Qwen3.6-27B** | 27B dense | 262,144 (per vLLM recipe) | 77.2; Terminal-Bench 2.0 59.3; SWE-bench Pro 53.5 | Not confirmed in my results (other Qwen3.5/3.6 open models are Apache 2.0) **[unverified]** | Highest published coding score of the small models. |
| **Qwen3.6-35B-A3B** | 35B / 3B MoE | 262K **[unverified]** | 73.4; Multilingual 67.2; SWE-bench Pro 49.5; Terminal-Bench 2.0 51.5 | Apache 2.0 | A cheaper MoE alternative to Coder-Next. |
| **Qwen3.5-122B-A10B** | 122B / 10B | ~262K | 72.0 | Apache 2.0 | Too big for one 96 GB card in FP8 (~122 GB weights, my arithmetic). |
| **Qwen3.5-397B-A17B** | 397B / 17B | ~262K | 76.2–76.4 (sources differ) | Apache 2.0 | Needs 4–8 datacenter GPUs. Out of scope. |
| Qwen3-Coder-480B-A35B / 30B-A3B | 480B/35B, 30B/3B | 256K native | Older generation. 480B FP8 needs 8×H200 per the vLLM recipe. | Apache 2.0 **[unverified]** | Superseded by Coder-Next for this purpose. |

- Terminal-Bench numbers use Qwen's Harbor/Terminus-2 harness. Don't compare them with other harnesses.
- Some arXiv and forum results mention "Qwen3.8" / "Qwen3.8-Flash-Next". I could not reconcile them with an official release. If a Qwen3.8 coder exists, check HF before locking in.
- Tool-calling quality: Qwen uses an XML-style tool-call format, parsed by `qwen3_coder` in vLLM and SGLang.
  - One community report says `qwen3_coder` produced degenerate output on long inputs with tool calls, and `qwen3_xml` fixed it.
  - A separate report says that on Qwen3.6, `qwen3_coder` handled unclosed-thinking cases where `qwen3_xml` did not.
  - Both are single-user reports, so test both parsers with your harnesses.
  - A vLLM tool-call fix PR (#40783) improved Qwen3.5/Coder-Next but regressed one Qwen3.6-27B test (100% → 93%).

## 2. Quantization

- **FP8**
  - Official `Qwen3-Coder-Next-FP8` and `Qwen3.6-27B-FP8` exist (fine-grained FP8, block size 128).
  - Quality loss is expected to be negligible. A Qwen3.5-9B test showed no GSM8K loss and 1.76× speed, and an FP8 Qwen3.6-27B scored about the same as AWQ in one study. Neither is a direct coding benchmark of the official FP8 model.
  - Coder-Next FP8 weights: ~77.3 GiB (MI300X test).
- **FP8 KV cache: avoid for now.** One MI300X test saw degenerate output (repeating punctuation) in 137/144 cells with FP8 KV cache, and the default backend had no failures. A DGX Spark user saw similar problems regardless of KV quantization, so the cause is not clear.
- **AWQ/GPTQ 4-bit:** only community builds exist.
  - A GPTQ W4A16 Coder-Next build: perplexity 9.34 vs 7.74 for bf16 (+20.5%).
  - One W4A16/GPTQ Qwen3.6-27B checkpoint returned punctuation-only garbage.
  - Not recommended for tool-calling agents without your own eval.
- **GGUF:** no coding-quality measurements found for Coder-Next. llama.cpp is fine for one user, but there is no data on parallel slots with Coder-Next, and it falls behind vLLM/SGLang under concurrency (one thesis).
- **NVFP4** runs on Blackwell cards (Jarvis Labs has an RTX PRO 6000 write-up), but I did not evaluate its quality for coding.

## 3. VRAM sizing (3 agents × 64–128k)

- **KV per token**
  - Coder-Next has 48 layers, 12 of them full attention with 2 KV heads × head-dim 256. That gives ≈ 12×2×256×2×2 B ≈ **24 KiB/token in bf16**. This is my arithmetic, matching the Qwen3-Next 80B-A3B figure. **[unverified for Coder-Next's config.json]**
  - The 36 DeltaNet layers hold a fixed-size state per sequence, which is small.
- **Totals**
  - 3×64k = 196k tokens ≈ 4.5 GiB. 3×128k = 393k tokens ≈ 9 GiB.
  - Add 4–6 GiB for activations/CUDA graphs **[estimate]**.
- **Fit**
  - **RTX PRO 6000 96 GB** (~89 GiB usable): 77 + 9 + ~5 ≈ 91 GiB at 128k. Very tight, so plan on **~64–100k each**, or lower `--max-model-len` and check `--gpu-memory-utilization`.
  - **H200 141 GB:** comfortable, with room for 128k × several agents.
  - **H100/A100 80 GB:** FP8 weights (77 GiB) do not fit with any KV. Needs TP=2. Lambda benchmarked on 4×H100.
  - **L40S 48 GB:** does not fit Coder-Next in FP8. Use a ≤27–35B model (B above).
- The vLLM docs recommend lowering the 256K default context. Set `--max-model-len` to 131072 or less.

## 4. Serving engines

| Engine | OpenAI API | Qwen tool parser | Prefix cache | Verdict |
|---|---|---|---|---|
| **vLLM** (≥0.15 for Coder-Next, ≥0.17 for Qwen3.6) | Yes | `--enable-auto-tool-choice --tool-call-parser qwen3_coder` (also `qwen3_xml`); `--reasoning-parser qwen3` for Qwen3.6 | Automatic prefix caching exists. Hit rate with the hybrid DeltaNet layers **[unverified]** | **Default pick.** Official model-card and recipe support. MTP speculative decoding supported for 3.6 (`{"method":"mtp","num_speculative_tokens":1}`). |
| **SGLang** | Yes | `--tool-call-parser qwen3_coder` (official Coder-Next cookbook) | RadixAttention. One low-authority blog says it hits 10–15 pts higher than vLLM on multi-turn agents | Close second. Within ~2% of vLLM on synthetic load (H200, Coder-30B). Consider it if agent prefix reuse is poor on vLLM. |
| **llama.cpp** (llama-server) | Yes | Built-in templates; no data on Coder-Next | Slot-based prompt cache | Fine solo, not for 3+ agents. No concurrency data on this model. |
| TensorRT-LLM etc. | | | | Not evaluated. |

- **Cold start**
  - Weight loading for 64 GiB took ~29 s from S3 with Run:ai Model Streamer on EKS. `torch.compile` and graph capture took ~53 s on top (AWS blog).
  - Scaling to ~77 GiB: **~1.5–3 min from instance running to ready** is my estimate **[unverified]**.
  - Instance boot plus driver/container pull adds to that. A custom AMI/image with weights baked into the EBS volume avoids the network pull. Snapshot restore from S3 can be slow on first read.

## 5. Expected speed on candidate GPUs

Real measurements are scarce. Everything marked as an estimate is mine.

| GPU | Data found | Per-agent estimate for 3 agents |
|---|---|---|
| **RTX PRO 6000 96GB**, Coder-Next FP8, vLLM | CloudRift: ~988 tok/s aggregate at ≤32 concurrent (TTFT 5.4 s); vLLM at 40 concurrent: 1,207 tok/s. Jarvis Labs: scales to ~32 users, then TTFT degrades (~35 s at 64). Short requests peak >2,600 tok/s. | With only 3 streams, per-stream decode should be well above the ~30 tok/s/stream implied by 32-way load. **~80–150 tok/s [estimate]**. |
| **H100 80GB** | Lambda: Coder-Next on **4×H100**: ~1,810 tok/s at 32 concurrent, 16 ms ITL. No single-GPU number. | Needs TP=2+ for FP8 Coder-Next. A single H100 suits only the 27B/35B models. |
| **H200 141GB** | No Coder-Next number. 480B on 8×H200 is in the vLLM recipe. | Faster than H100 for decode (more bandwidth) **[estimate]**. Fits Coder-Next on one GPU. |
| **B200** | CloudRift: ~2.8× H200 on a 480B AWQ test. | Overkill for 3 agents. `p6-b200.48xlarge` is ~$82/h (Capacity Blocks page). |
| **L40S 48GB** | Nothing found for these models | 27B dense FP8 should be bandwidth-bound (864 GB/s) **[estimate]**. |
| **A100 80GB** | Nothing found | No native FP8 compute on Ampere **[unverified]**. Skip. |

- Agent workloads are prefill-heavy (long contexts, many tool-result turns), so time-to-first-token matters more than peak decode. Prefix caching is what keeps TTFT low.

## 6. Cloud notes (you have aws, gcloud, tailscale)

- **AWS G7e** (RTX PRO 6000 Blackwell, 96 GB per GPU): GA Jan 2026. `g7e.2xlarge` (1 GPU, 8 vCPU, 64 GiB RAM) ≈ $3.36/h in us-east-1 per aggregators, spot ≈ $0.93–1.41/h. Available in us-east-1/2 at launch, later London, Oregon, Seoul, Spain. Largest size `g7e.48xlarge` has 8 GPUs. Confirm the price on the AWS pricing page.
- **GCP G4** (RTX PRO 6000): `g4-standard-48` (1 GPU, 48 vCPU, 180 GiB) ≈ $4.50/h on-demand, ≈ $2.25/h spot (official pricing table snapshot). More vCPUs than you need.
- **AWS G6e (L40S):** `g6e.xlarge` ≈ $1.86/h (aggregator).
- **H100/H200** are only sold as 8-GPU instances on AWS (`p5`/`p5e`), which is overkill. I found no p5e price.
- **Pattern:** on instance boot, start Tailscale (an auth key, tagged node) and vLLM. Bind vLLM to the tailscale interface only. Set `--api-key` as well. Add an idle shutdown (a watchdog that stops the instance when there are no requests for N minutes).
- Spot instances can be reclaimed mid-session, which would kill the agents' runs. Use spot only if that's acceptable.

## 7. Starting command (config A), to verify on first run

```
vllm serve Qwen/Qwen3-Coder-Next-FP8 \
  --max-model-len 98304 --gpu-memory-utilization 0.92 \
  --enable-auto-tool-choice --tool-call-parser qwen3_coder \
  --enable-prefix-caching --max-num-seqs 8
```

- Default (bf16) KV cache. Do not add `--kv-cache-dtype fp8`.
- Try `qwen3_xml` if long tool-call outputs degenerate.
- Flags are from the model card, the AMD day-0 guide, and the general vLLM pattern. Check them against your installed vLLM version.

## 8. Gaps / not checked

- No single-GPU H100/H200/L40S numbers for these models. Per-agent tok/s above are estimates.
- Coder-Next's `config.json` (KV per token, DeltaNet state size) not read.
- Whether vLLM prefix caching works well on the hybrid layers: not confirmed.
- Whether Qwen3.6-27B is Apache 2.0, its KV footprint, and any FP8 quality delta on coding: not confirmed.
- opencode/zed-specific tool-call behaviour with Qwen's XML format: not tested.
- Prices come from aggregators, not the official price lists, except the GCP table snapshot and the AWS Capacity Blocks page.

## Sources

- Coder-Next overview: [chatforest review](https://chatforest.com/reviews/alibaba-qwen3-coder-next-efficient-coding-agent-review/), [Unsloth guide](https://unsloth.ai/docs/models/qwen3-coder-next), [HF model](https://huggingface.co/qwen/qwen3-coder-next), [FP8](https://huggingface.co/Qwen/Qwen3-Coder-Next-FP8), [AMD day-0 (vLLM FP8 command)](https://www.amd.com/en/developer/resources/technical-articles/2026/day-0-support-for-qwen3-coder-next-on-amd-instinct-gpus.html)
- Architecture: [Azure catalog](https://ai.azure.com/catalog/models/qwen--qwen3-coder-next), [Raschka gallery, Qwen3-Next](https://sebastianraschka.com/llm-architecture-gallery/models/qwen3-next-80b-a3b.md)
- Qwen3.5 / 3.6: [llm-stats compare](https://llm-stats.com/models/compare/qwen3.5-397b-a17b-vs-qwen3.5-122b-a10b), [Qwen3.6-27B blog](https://qwen.ai/blog?id=qwen3.6-27b), [HF Qwen3.6-27B](https://huggingface.co/Qwen/Qwen3.6-27B), [labellerr 35B-A3B](https://www.labellerr.com/blog/qwen3-6-35b-a3b-open-source-ai-model/), [vLLM recipe 3.6-27B](https://recipes.vllm.ai/Qwen/Qwen3.6-27B)
- Tool parsers: [vLLM qwen3coder parser docs](https://docs.vllm.ai/en/v0.23.0/api/vllm/tool_parsers/qwen3coder_tool_parser/), [vLLM forum thread](https://discuss.vllm.ai/t/critique-my-vllm-configuration-for-qwen3-coder-next/2434), [NVIDIA forum, tool calling fix](https://forums.developer.nvidia.com/t/qwen3-5-tool-calling-finally-fixed-possibly/366451?page=3), [Qwen3.6 tool-calling post](https://allanchan339.github.io/bug-fixes/2026/04/29/Qwen36-27B-tool-calling.html)
- Quantization: [FP8 discussion](https://huggingface.co/Qwen/Qwen3-Coder-Next-FP8/discussions/5), [GPTQ build](https://huggingface.co/qtum/Qwen3-Coder-Next-GPTQ), [spark-vllm-docker issue](https://github.com/eugr/spark-vllm-docker/issues/115), [coding-model benchmark post](https://blog.desigeek.com/post/2026/06/benchmarking-coding-models/)
- Speed: [CloudRift RTX 5090/PRO 6000](https://www.cloudrift.ai/blog/optimizing-qwen3-coder-rtx5090-pro6000), [Jarvis Labs](https://jarvislabs.ai/blog/coding-model-rtx-pro-6000), [Lambda](https://lambda.ai/inference-models/qwen/qwen3-coder-next), [CloudRift B200](https://www.cloudrift.ai/blog/benchmarking-b200), [vLLM Coder-480B recipe](https://recipes.vllm.ai/Qwen/Qwen3-Coder-480B-A35B-Instruct)
- Engines: [Spheron vLLM vs SGLang](https://www.spheron.network/research/vllm-vs-sglang-coding-agents/), [SGLang Qwen3-Coder cookbook](https://docs.sglang.io/cookbook/autoregressive/Qwen/Qwen3-Coder), [engine thesis](https://hps.vi4io.org/_media/research/theses/yining_liu_performance_evaluation_of_llm_inference_engines.pdf)
- Cold start: [NVIDIA Run:ai Model Streamer](https://developer.nvidia.com/blog/reducing-cold-start-latency-for-llm-inference-with-nvidia-runai-model-streamer), [AWS EKS fast model loading](https://aws.amazon.com/blogs/containers/fast-model-loading-for-ai-inference-on-amazon-eks)
- Pricing: [AWS G7e launch](https://aws.amazon.com/blogs/aws/announcing-amazon-ec2-g7e-instances-accelerated-by-nvidia-rtx-pro-6000-blackwell-server-edition-gpus), [g7e.2xlarge price](https://calculator.holori.com/aws/ec2/g7e.2xlarge/us-east-1), [AWS Capacity Blocks](https://aws.amazon.com/ec2/capacityblocks/pricing), [GCP accelerator pricing](https://cloud.google.com/products/compute/pricing/accelerator-optimized), [g6e.xlarge](https://calculator.holori.com/aws/ec2/g6e.xlarge)
