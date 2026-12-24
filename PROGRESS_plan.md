# Portable GPU cluster — planning progress

Goal: on-demand cloud GPU endpoint serving Qwen coding models to local harnesses (opencode, zed, ...), >=3 concurrent agents, fast up/down.

## Stages
- [x] 1. Research (parallel): models+serving -> research/models.md; providers+GPUs+pricing -> research/providers.md; client connectivity+lifecycle -> research/connectivity.md
- [x] 2. User review of design decisions (model, budget, GPU, provider, access)
- [x] 3. Write plan (awaiting user go) -> plan-for-review.md

## Findings / open items
- Decisions: Coder-Next FP8 default + switchable profiles; SkyPilot multi-cloud (RunPod/AWS/GCP); $250/mo, 8h/session, 15m idle; LiteLLM on Mac :4000 over Tailscale.
- Plan: PLAN.md
