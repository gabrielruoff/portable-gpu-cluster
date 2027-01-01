# Plan: measure the five open items on Qwen4-35B-A3B and make it the default

For an implementing agent. Repo: `portable-cluster`. Read `pc`, `cluster.yaml`, `profiles/h200-qwen38-27b.env` (the current default), `profiles/h200-qwen36-35b-a3b-1m.env` (the 1M comparison), `scripts/bench.sh` and `research/h200-models.md` (Qwen4 notes, lines 30-33) first.

## Goal and constraints
- Goal: a measured `profiles/h200-qwen4-35b-a3b.env` (Qwen/Qwen4-35B-A3B-FP8, one H200, 1,048,576 native context, no YaRN), then make it the `pc` default.
- Every launch costs money: about $5.29/h, ledger counts $6.00/h. Total below is about 7.25 GPU-hours, about $44. Get the user's go before the first `pc up`, and again before changing the default.
- Never run two launches at once; `pc down` between them. Record each result as a dated `# Measured` comment in the profile and one README bullet.
- Unverified inputs, check before spending: the vLLM version (research says >= 0.36.0, nightly wheel or `vllm/vllm-openai:qwen4`), the `qwen4` tool and reasoning parser names, the MTP flag, and the exact HF repo id. Take them from the vLLM recipe and model card, not from memory.

## Step 0: make Qwen4 launchable (no GPU, about 1-2 h of agent work)
- `cluster.yaml` hardcodes `vllm==0.19.1` and `--tool-call-parser qwen3_coder`. Add a `VLLM_VERSION` env (default `0.19.1`) passed by `pc` like the other envs; the profile sets the new version. The parser is already overridable through `VLLM_EXTRA_ARGS` (last value wins).
- Write the profile with `--max-num-seqs 3`, the recipe's parsers, and MTP off for the first launch.
- Extend `tests/test_pc.sh` for the new env; all of `tests/test_pc.sh`, `test_run_section.sh`, `test_watchdog.sh` must pass.
- Cluster usable for coding: yes, nothing is running; any existing profile works as usual.

## Test 1: KV capacity and boot (replaces the "L40S KV capacity" item)
- Launch the profile. Record minutes to healthy, and the log lines `GPU KV cache size` and `Maximum concurrency for 1,048,576 tokens`. Check whether the NVFP4 KV cache is active on Hopper (H200 has no native FP4).
- Pass: concurrency >= 3. Otherwise lower `--max-num-seqs` or `MAX_MODEL_LEN` and relaunch.
- Optional, only if the user wants the cheap profiles kept: same two log lines for `qwen36-27b` and `qwen36-35b-a3b` on L40S (2 launches, about 25 min each, about $2), then raise their 32k placeholder.
- Time: about 20 min (12-15 boot, 5 reading logs). Coding on the cluster: no, it is booting.

## Test 2: tool parser (replaces "qwen3_coder vs qwen3_xml on Qwen3.8")
- With the `qwen4` parser: `scripts/bench.sh` and `scripts/e2e-opencode.sh qwen`, then 20 tool-call turns through LiteLLM (OpenAI and Anthropic APIs). Count malformed or unparsed calls.
- Relaunch with `TOOL_CALL_PARSER=qwen3_coder` only if the `qwen4` parser shows failures.
- Time: about 20 min on the running cluster; plus 20 min if a relaunch is needed. Coding: no, each parser needs its own launch and your requests would mix into the counts.

## Test 3: MTP speed (replaces "Qwen3.6-35B-A3B with MTP")
- Baseline without MTP: tok/s and time to first token for 1 and 3 agents at 2k and 58k prompts (same method as the 3.6-1m profile comments).
- Relaunch with MTP (3 draft tokens, then 1 if 3 loses). Repeat the runs; read the spec-decode acceptance rate from `/metrics`.
- Keep MTP only if per-agent tok/s improves at 3 agents.
- Time: about 75 min (15 baseline, 2 relaunches at 15 each, 2 x 15 runs). Coding: no, extra load changes every number.

## Test 4: prefix caching on the hybrid (GDN) layers
- Send one 250k-token prompt, then the same prompt with a new 200-token suffix. Compare time to first token and `vllm:prefix_cache_hits_total` / `queries_total` deltas. Repeat as a 5-turn agent conversation.
- Pass: second request's first token in under 2 s and hits grow by about the prefix length. On failure, record it and report; do not try to fix vLLM.
- Time: about 15 min on the running cluster. Coding: no, other requests evict cache blocks and hide the result.

## Test 5: long-context quality (replaces "YaRN effect on coding quality")
- Qwen4 needs no YaRN, so this measures quality at length directly. Fixed task set of 10 coding tasks with checkable answers (a planted bug to find and patch, with a test that passes or fails), each run at 58k, 250k, 500k and 1M of real repo padding; temperature 0.
- Run the 58k and 250k sizes on the current default `h200-qwen38-27b` (native 262,144, so nothing larger fits; keep prompt plus output under that).
- Run the full set on `h200-qwen36-35b-a3b-1m` (YaRN factor 4) as the long-context comparison; this also closes the original YaRN item.
- Also time 3 x 1M prompts at once, as in the 3.6-1m measurements.
- Pass for the switch: Qwen4 solves at least as many tasks as the default 3.8-27B at 58k and 250k, and at least as many as 3.6 at 500k and 1M.
- Time: about 4.25 h (Qwen4 about 90 min, relaunch 15, 3.8-27B about 30 min, relaunch 15, 3.6 about 100 min since its 1M prefill takes over 2 min each). Coding: no. 1M prefills are serialized and drop other requests to 1-2 tok/s.

## Can the user code on the cluster meanwhile?
- No during Tests 1-5: there is one cluster (`pc`), one model at a time, and the gateway's `qwen` alias points at whatever is under test. User traffic would distort the numbers and be slowed by them.
- Yes during Step 0 and between tests. Simplest schedule: run Tests 1-4 in one sitting (about 2.25 h), hand the cluster back, run Test 5 later (about 4.25 h).

## Finish
- Report results and the recommendation; stop for the user's go.
- On go: set the default in `pc:187`, the README profile table and measurements, and the stub profile name in `tests/test_pc.sh` (the same three edits that made `h200-qwen38-27b` the default, and commit "Make h200-qwen36-35b-a3b-1m the default pc profile" before it). Update `research/h200-models.md` open items. PR, not a push to main.
