# Cloud GPU providers for on-demand Qwen coding endpoint (research, 2026-12-18)

Research only. Nothing was provisioned. Prices come from web search snippets; many conflict between pages and dates. **Anything marked (unverified) must be checked on the provider page before budgeting.** I did not open provider pages directly, only search results.

## Recommendation

1. **Default: RunPod Pod (Secure or Community) with a network volume, driven by `runpodctl`/REST/GraphQL API, reached over Tailscale.** One RTX PRO 6000 96GB (~$1.99-2.69/hr) or an H100 80GB (~$2.69-4.39/hr) runs a 30B-A3B coder at FP8 with room for 3+ agents. Per-second billing, no egress fees (per RunPod docs), cheap volume ($0.07/GB-mo). You control start/stop with one API call.
2. **Fallback / zero-ops: Modal** with GPU memory snapshots + a Volume. Per-second billing, scale-to-zero, and it is the best-documented fast cold start (~12s claimed for a small model, unverified). Costs more per GPU-hour (H100 ~$4.29/hr). Egress billing began 2026-10-01 (rate unverified).
3. **Cheapest, flakiest: Vast.ai** (H100 from ~$1.73/hr, RTX PRO 6000 from ~$1.33/hr, unverified). Host variance, no uniform boot time, storage billed while stopped. Fine for experiments, poor for "quick and predictable".
4. **Use AWS/GCP only if you want your existing CLIs/credits.** GCP G4 (RTX PRO 6000) spot at ~$0.45-0.90/hr (conflicting snapshots) is the cheapest big-VRAM option if spot capacity exists. AWS g6e.xlarge (1x L40S 48GB) ~$1.86/hr on-demand fits only a ~4-bit 30B model, not Coder-Next.
5. **Skip Together/Fireworks dedicated for this use**: $5.40-8.00/hr per H100, and Fireworks scale-to-zero returns 503 while cold. They only make sense for a model they already host.

**Model sizing drives the GPU choice** (third-party numbers, unverified):
- Qwen3-Coder-30B-A3B (30.5B total, 3.3B active): 4-bit fits 24-32GB cards; one test on an RTX 5090 got ~1,157 tok/s at 16 concurrent requests. FP8 needs ~32GB+ weights, so use 48-96GB. L40S 48GB or RTX PRO 6000 96GB are enough.
- Qwen3-Coder-Next (80B total, 3B active): FP8 ~92GB runtime does not fit an 80GB H100; INT4/AWQ ~46GB does. RTX PRO 6000 96GB ran FP8 at 32 concurrent requests (~988 tok/s, TTFT ~5.4s), H200 141GB has headroom.
- 3 concurrent agents is a light load for either model on a single 96GB card.

## Tradeoff table

| Provider | Cheapest fitting GPU (on-demand) | Spot/community | Billing | Spin-up (est.) | Weights storage | Automation | Idle auto-stop | Egress | Scale-to-zero fit for agent sessions |
|---|---|---|---|---|---|---|---|---|---|
| RunPod pods | RTX PRO 6000 $1.99-2.69; H100 SXM $2.69-4.39; H200 $3.59-5.29; A100 80G $1.19-2.19; L40S $0.79-0.99 (conflicting pages) | Community Cloud = cheaper tier | per second | ~1-3 min boot + image pull; weights from volume ~1-2 min (unverified) | Network volume $0.07/GB-mo (<1TB), $0.05 beyond; pinned to one datacenter | REST/GraphQL, `runpodctl`, community Terraform (unverified) | none built-in; script it | none per docs | Pod: you start/stop. Good |
| RunPod serverless | same GPUs, flex/active per-second rates (not verified) | n/a | per second, idle timeout default 5s | cold start vLLM 60-120s even with FlashBoot (third-party); RunPod says 5min to 90s | network volume, one per datacenter | good API | idle timeout setting | none per docs | Fits if timeout set to 10-30 min; requests queue (no 503) |
| Vast.ai | H100 from $1.73 (median $1.93); RTX PRO 6000 from $1.33 (median $1.73); A100 from $0.35-0.84 | interruptible bids, ~50%+ off | per second | highly variable, host-dependent | local to host; billed while stopped | `vastai` CLI + API, good | none | host-set, often free | Poor: instances die on host/bid events |
| Lambda | H100 SXM $3.29-4.29 single; A100 80G ~$2.79; H200 no public rate | none | per minute (unverified) | ~3-5 min VM boot (unverified) | Filesystem ~$0.20/GB-mo, billed while idle, same region only | API (list/create/delete FS), Terraform unverified | none | none stated (2023) | Manual only; capacity often sold out (unverified) |
| Modal | H100 $4.29 ($0.001192/s); H200 $4.99; A100 80G $2.69; L40S $1.99; RTX PRO 6000 ~$3.03 (older rate) | none | per second, only while running | snapshot ~12s claimed, otherwise 1-2 min | Volumes, 1-2 GB/s read | Python SDK/CLI, no Terraform | `scaledown_window` 2s-60min | billed since 2026-10-01, rate unverified | Best fit if the harness tolerates cold start |
| AWS EC2 | g6e.xlarge L40S $1.86; g6e.12xlarge 4xL40S $10.49; p5.48xlarge 8xH100 $55.04 ($6.88/GPU); p5e H200 $39.80/8 | g6e.xlarge ~$0.87 (one source $0.43); p5 spot ~$16.5/8 GPU, rarely available | per second (Linux) | 2-5 min boot + weights from EBS/S3 | EBS ~$0.08/GB-mo (unverified), snapshots | best: CLI, Terraform, CDK, SSM | none built-in; Lambda/EventBridge script | $0.09/GB out (third-party) | Manual start/stop |
| GCP | G4 RTX PRO 6000 1-GPU ~$4.50; A3 H100 not found | Spot ~$0.45-0.90, Flex-start ~$2.25 | per second | 2-5 min | PD/Hyperdisk | `gcloud`, Terraform | none | standard GCP egress | Manual start/stop |
| Hyperbolic | H100 SXM $3.19; H200 $3.99 (Aug 2026 snapshot) | spot market exists | per hour | minutes | unverified | API | none | unverified | Poor (hourly billing) |
| Shadeform | marketplace over 15-30 clouds, 0% fee; price = underlying provider | Spot launched | provider-defined | provider-defined | volumes API | REST `POST /v1/instances/create`, templates | none | provider-defined | Useful as a price/availability shopper |
| Together dedicated | H100 $5.40-5.49; H200 $6.60 or contact sales | none | per minute | minutes | n/a (managed) | API/CLI | not verified | n/a | Poor value |
| Fireworks on-demand | H100/H200 $8.00 ($0.134/min); B200 $13 | none | per GPU-second, no charge for startup | scale-from-zero returns 503 during scale-up | managed | API | scale-to-zero window default 1h, min 5m; deleted after 7 days idle | n/a | Poor value; 503 on cold |

## Per-provider notes

### RunPod
- Pods and serverless. Console pricing page updated 2026-07-27 per search summary; pages disagree on prices (H100 SXM $2.69-4.39, H200 $3.59-5.29, A100 $1.19-2.19, L40S $0.79-0.99, RTX PRO 6000 $1.99-2.69).
- Network volume: $0.07/GB-mo first TB. Serverless attaches one volume per datacenter; each worker gets exactly one volume. A volume is tied to a datacenter, so GPU availability is limited to that location (cross-region limit).
- Docs state no ingress/egress fees for pods; some third-party sites claim $0.05/GB (conflict).
- Serverless: billed from worker start to stop, rounded up to the second. Idle timeout defaults to 5s, flex workers scale to zero, active workers run 24/7. RunPod docs recommend network volumes + FlashBoot to reduce cold start. Tests report vLLM cold start still 60-120s.
- Sources: https://www.runpod.io/console/pricing, https://docs.runpod.io/storage/network-volumes, https://docs.runpod.io/serverless/pricing, https://docs.runpod.io/serverless/troubleshooting, https://www.runpod.io/blog/cut-vllm-cold-starts-runpod-serverless, https://dev.to/sergeyshmakov/how-runpod-flashboot-actually-works-4-request-test-49of

### Vast.ai
- Marketplace; prices set by hosts. Nov 2026 snapshot: H100 SXM from $1.73, median $1.93; A100 SXM4 $0.35/$0.84; RTX PRO 6000 S $1.33/$1.73 (third party). H100/H200/A100 80GB limited hosts; RTX PRO 6000 reliably available per one source.
- Interruptible rentals use bids, ~50%+ discount, instance paused or killed when outbid. Storage billed while stopped; only deleting stops it.
- CLI: `vastai search offers`, plus API.
- Sources: https://markaicode.com/pricing/vast-ai-pricing/, https://docs.vast.ai/documentation/instances/pricing, https://docs.vast.ai/documentation/instances/rental-types, https://vast.ai/article/Rental-Types

### Lambda
- Third-party: H100 SXM $3.99 (8-GPU) / $4.29 (single); older capture $3.29 and $2.49 PCIe; A100 80GB SXM $2.79; no public H200 on-demand rate as of Oct 2026. Could not confirm from lambda.ai/pricing.
- Filesystem example rate $0.20/GB-mo, billed hourly while it exists, API supports list/create/delete. Terraform support: not found.
- Sources: https://www.lambda.ai/pricing, https://www.spheron.network/blog/lambda-cloud-h100-pricing-2026/, https://docs.lambda.ai/public-cloud/on-demand/billing, https://docs.lambdalabs.com/on-demand-cloud/file-systems

### Modal
- Rates per second (likely current after the 2026-12-02 increase, unconfirmed): H200 $0.001386 (~$4.99/hr), H100 $0.001192 (~$4.29), A100 80GB $0.000747 (~$2.69), A100 40GB $0.000608, L40S $0.000553 (~$1.99). Earlier card: RTX PRO 6000 $0.000842/s (~$3.03). Region pinning multipliers 1.15x or 1.75x (third party).
- Billed only while the function executes, including idle time inside `scaledown_window` (default 60s, 2s-60min).
- Volumes load weights at ~1-2 GB/s. GPU memory snapshots with vLLM sleep mode claim ~118s to ~12s for a 3B model (third party, unverified for 30B).
- Egress charged from 2026-10-01, rate not confirmed.
- Sources: https://modal.com/pricing, https://pricingsaas.com/news/article/modal-raised-rates-on-its-top-tier-gpus, https://modal.com/docs/guide/cold-start, https://modal.com/docs/examples/vllm_snapshot, https://modal.com/docs/guide/network-egress-billing

### AWS
- g6e.xlarge $1.861/hr on-demand, spot $0.43-0.87 (sources differ); g6e.12xlarge $10.493, spot $3.48-4.72. p5.48xlarge $55.04 on-demand, spot ~$16.53 (undated, unreliable availability). p5e.48xlarge $39.80 after a January 2026 15% increase. Capacity Blocks ~$5.19/GPU-hr (third party). No single-GPU H100/A100 instance (p5 and p4d are 8-GPU); use g6e or Capacity Blocks.
- Quotas: new accounts need GPU vCPU quota increases (unverified for this account). Check with `aws service-quotas`.
- Sources: https://aws.amazon.com/blogs/aws/announcing-up-to-45-price-reduction-for-amazon-ec2-nvidia-gpu-accelerated-instances/, https://www.theregister.com/2026/01/05/aws_price_increase/, https://compute.doit.com/spot/us-east-1/g6e.xlarge, https://instances.vantage.sh/aws/ec2/g6e.12xlarge, https://www.doit.com/compute/spot/us-east-1/p5.48xlarge

### GCP
- G4 g4-standard-48 (1x RTX PRO 6000): ~$4.50 on-demand, ~$2.25 Flex-start, Spot $0.45 (English page) vs $0.90 (German page). Column scrambling in the scrape. A3/A2 prices not found. Spot price changes at most once per 30 days.
- Source: https://cloud.google.com/products/compute/pricing/accelerator-optimized?hl=en, https://cloud.google.com/products/compute/gpus-pricing

### Hyperbolic, Shadeform
- Hyperbolic: H100 SXM $3.19, H200 $3.99, B200 $5.99 (Aug 2026 tracker); prices moved a lot during 2026. https://hyperbolic.xyz/pricing, https://docs.hyperbolic.xyz/docs/gpu-marketplace-pricing
- Shadeform: unified API over 15-30+ clouds, 0% marketplace fee, `GET /v1/instances/types`, `POST /v1/instances/create`, volumes and templates. https://shadeform.ai, https://github.com/shadeform/docs

### Together, Fireworks
- Together: H100 ~$5.40-5.49, H200 $6.60 or contact sales, billed per minute while running. https://docs.together.ai/docs/dedicated-endpoints/pricing.md
- Fireworks: H100/H200 $8.00/hr, B200 $13, per GPU-second, no charge for startup. Scale-to-zero after 1h default (min 5m), returns 503 while scaling up, deleted after 7 days idle. https://fireworks.ai/pricing, https://docs.fireworks.ai/deployments/autoscaling

## Does serverless scale-to-zero fit long agent sessions?

Partly. Agent harnesses (opencode, zed) hold sessions open for minutes to hours with bursts of requests. Set the idle window (Modal `scaledown_window`, RunPod idle timeout) to 10-30 minutes so one session stays warm; you pay for that idle time. Risks: first request after a gap waits 1-2 minutes (RunPod cold vLLM, per third-party tests) and may exceed harness timeouts; Fireworks returns 503 instead of queueing. A pod you start by hand when you sit down and stop when you finish is simpler and often cheaper at 40+ hr/month.

## Monthly cost estimates

Assumptions: billed hours equal GPU-hours used, plus ~10% for boot and idle tail; one GPU. Storage: 80GB weights on a volume. Egress ignored (small text traffic). Rates are midpoints of the conflicting numbers above, so treat as ±30%.

| Option | $/hr | 10 hr | 40 hr | 100 hr | Storage/mo |
|---|---|---|---|---|---|
| RunPod RTX PRO 6000 pod | ~2.30 | ~$25 | ~$100 | ~$250 | ~$6 (80GB @ $0.07) |
| RunPod H100 SXM pod | ~3.50 | ~$39 | ~$154 | ~$385 | ~$6 |
| RunPod L40S pod (4-bit 30B only) | ~0.90 | ~$10 | ~$40 | ~$99 | ~$6 |
| Vast.ai RTX PRO 6000 (median) | ~1.73 | ~$19 | ~$76 | ~$190 | host storage fee |
| Vast.ai H100 (median) | ~1.93 | ~$21 | ~$85 | ~$212 | host storage fee |
| Modal H100 | 4.29 | ~$47 | ~$189 | ~$472 | Volume (rate unverified) |
| Modal L40S | 1.99 | ~$22 | ~$88 | ~$219 | Volume (rate unverified) |
| Lambda H100 (single) | ~4.29 | ~$47 | ~$189 | ~$472 | ~$16 (80GB @ $0.20) |
| AWS g6e.xlarge on-demand | 1.86 | ~$20 | ~$82 | ~$205 | EBS ~$6-7 (unverified) |
| AWS g6e.xlarge spot | ~0.87 | ~$10 | ~$38 | ~$96 | EBS |
| GCP G4 RTX PRO 6000 spot | 0.45-0.90 | ~$5-10 | ~$20-40 | ~$50-99 | disk |
| GCP G4 RTX PRO 6000 on-demand | ~4.50 | ~$50 | ~$198 | ~$495 | disk |
| Fireworks H100 | 8.00 | ~$88 | ~$352 | ~$880 | none |

## Suggested next steps (not done)

1. Check the live RunPod console for RTX PRO 6000 and H100 prices in the region where you create the network volume.
2. Pick one model (Qwen3-Coder-30B-A3B FP8 on a 96GB card is the safe default) and benchmark 3 concurrent agents.
3. Keep a vLLM container image with weights on the volume; attach Tailscale so the endpoint is not public.
4. Write a start/stop script around the provider API; add a watchdog that stops the pod after N minutes with no requests, since nothing here stops pods automatically.

## Not verified / gaps

- No provider page was fetched directly; all figures are from search summaries, many from third-party blogs.
- Measured boot and weight-load times for these exact models were not found; the spin-up figures are estimates except where cited.
- RunPod serverless flex/active rates, Modal egress rate, Lambda current rates, Together auto-stop behaviour, Hyperbolic/Shadeform boot time and storage, AWS EBS price, GCP A3 price, and Terraform providers for RunPod, Lambda, and Vast were not confirmed.
- AWS/GCP GPU quota status for the user's accounts was not checked (no API calls made).
