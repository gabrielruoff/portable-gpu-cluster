# Context length for Qwen3.6-35B-A3B on one H200: `qwen` and `qwen-plan`

Date: 2026-12-31. Research only: nothing launched, no config changed. Labels: **[measured]** = read from this repo's live runs, the local opencode database, or the ledger. **[source]** = read in the model card, config or source code. **[third-party]** = published by others, not reproduced. **[inferred]** = my reasoning.

> Update 2026-12-31: the `pc` default is now `h200-qwen38-27b` (Qwen3.8-27B, native 262,144, no YaRN). This document was written while `h200-qwen36-35b-a3b-1m` was the default and served; "today", "current server" and the proposed default change below refer to that profile. With the new default, `pc` writes `limit.context` 262,144 (opencode compacts at 222,823), and Qwen3.8 acts on `reasoning_effort`, so `qwen` and `qwen-plan` now differ (section 5).

## 1. Recommendation

Go back to the native window, drop YaRN, and let opencode compact a little earlier than the server requires. Use the same numbers for both aliases.

| Setting | `qwen` (normal) | `qwen-plan` (deep thinking) |
|---|---|---|
| Server `MAX_MODEL_LEN` | 262144 | 262144 (same process) |
| YaRN | none: delete `--hf-overrides` | none (same process) |
| opencode `limit.context` | 200000 (auto-compacts at 170,000) | 200000 (auto-compacts at 170,000) |
| opencode `limit.output` | 32768 | 32768 |

How sure I am of each part:

- **Native server window, no YaRN: high confidence.** The case does not depend on YaRN having caused the runaways. Dropping it costs only the range above 262k, and no result here shows that range being useful.
- **200,000 on the client instead of 262,144: moderate confidence.** It rests on one third-party benchmark and one bad session. If you don't want the small `pc` change it needs, 262,144 (compacts at 222,823) is an acceptable fallback.
- **Same values for both aliases: high confidence while the model is Qwen3.6.** The aliases behave identically today, and different limits would cause a compaction when switching from plan to build.

**This will not stop the runaways by itself.** Most of them happened below 262k. The replay fix and a cap on thinking tokens (section 6) target them directly.

### What would change (not applied)

1. Add a new profile, for example `profiles/h200-qwen36-35b-a3b.env`. Copy the 1M one, set `MAX_MODEL_LEN=262144`, and delete the whole `--hf-overrides {...}` argument. Keep `-1m` as an opt-in profile.
2. `pc` writes `limit.context = MAX_MODEL_LEN` for every model, so 200,000 needs an optional profile variable. For example, set `CLIENT_CONTEXT=200000` in the profile, unset it next to `PROFILE_WARNING`, and use `--argjson len "${CLIENT_CONTEXT:-$MAX_MODEL_LEN}"` in the `models=` jq call.
3. Update the default in `pc`, the profile table in `README.md`, `tests/test_pc.sh`, and the sentence in `clients/README.md` covered in section 4.

**Before switching, compact any session longer than about 200k while the 1M server is still up.** One live session was at 591k tokens when I looked. A smaller window cannot take it whole, so opencode would have to shorten the history before summarizing it **[inferred from the 2.7.0 source]**.

## 2. What this cluster's own data shows

I matched every opencode turn to the profile that was serving it, using the ledger timestamps. "Runaway" here means 5,000 or more reasoning tokens in one turn. Snapshot taken about 02:00 UTC on 2027-01-01, while sessions were still running.

### Runaways by context length, YaRN factor 4 throughout [measured]

| Context at the turn | Turns | Runaways | Share | Hit the 32,768 cap |
|---|---|---|---|---|
| under 64k | 340 | 0 | 0% | 0 |
| 64k to 130k | 159 | 1 | 0.6% | 0 |
| 130k to 170k | 52 | 2 | 3.8% | 0 |
| 170k to 262k | 84 | 7 | 8.3% | 2 |
| over 262k | 119 | 3 | 2.5% | 1 |

- **Short prompts did not run away.** Factor 4 applied to all 499 turns under 130k, and one ran away. That argues against YaRN causing runaways at every length. It says nothing about subtler quality loss.
- **Crossing 262k did not make things worse.** The share fell. If running past the trained window were the trigger, it should have risen.
- **One session dominates.** 12 of the 13 runaways are in the same session, several of them back to back, so the turns are not independent and these shares are not general rates.
- **Another session is a counterexample.** On 2026-12-24 a session ran 164 turns up to 193k, about 59 of them above 130k. It had the same YaRN setting and the same replay bug, and its largest reasoning block was 1,115 tokens. Length, YaRN and the bug together are therefore not sufficient. Task or history content matters too.

The three capped turns differ in kind. I measured the share of repeated 12-word sequences in each:

| Context | Repeated | Reading |
|---|---|---|
| 187k | 8% | long thinking that never converged, not a verbatim loop |
| 229k | 70% | mostly a loop |
| 376k | 98% | almost entirely a loop |

Cost in the main session: the 12 runaways produced 184k of its 237k reasoning tokens and took about 25 minutes of generation. Its largest non-runaway reasoning block was 3,561 tokens.

### The replay fix went live during that session [measured]

The gateway restarted with the fix at 01:58:42 UTC. On the session's next turn:

- Its context went from 453,659 to 591,019 tokens, about 137k of it replayed thinking.
- The changed history broke the prefix cache. First token took 54.5 s, and three other sessions waited 53 to 58 s at the same moment.

Two consequences follow. Every runaway now stays in context until compaction, so a 32k runaway uses about 12% of a 262k window. And too few turns have run since the fix to say whether it cured anything.

### Is there a control without YaRN?

Only a weak one. `qwen36-27b` and `qwen38-27b` ran 561 turns without YaRN and had no block over 4,096 tokens. However, they never passed 111k context, most likely ran under a 4,096 output cap, and are different models. Fifteen of those turns ended at the length limit, so they may hide runaways that the cap cut short. **There is no native-window run of this model at 130k or more.** That is the central gap.

## 3. What YaRN does to this model

**The vendor advises against it unless needed [source].** The [model card](https://huggingface.co/Qwen/Qwen3.6-35B-A3B-FP8) says static YaRN is "potentially impacting performance on shorter texts", advises changing the RoPE settings "only when processing long contexts is required", and suggests factor 2.0 for a typical length of 524,288.

**The change applies at every length [source, computed].** I ran vLLM 0.19.1's YaRN formula on this model's config:

| | Factor 2 | Factor 4 |
|---|---|---|
| Rotary frequencies changed | 17 of 32 | 17 of 32 |
| Slowest frequencies scaled to | 1/2 | 1/4 |
| Boost to the rotary part of each attention score | x1.14 | x1.30 |

- The unchanged frequencies have wavelengths up to about 7,300 tokens, so nearby word order is mostly preserved. Positions tens of thousands of tokens apart look closer together than in training.
- The boost applies even to a 2k prompt.
- Exposure is limited: only 10 of 40 layers use attention, and only a quarter of each head is rotary. The other 30 layers have no RoPE. Expect less damage than on a fully attention-based model **[inferred]**.

**Published evidence inside the native window is thin and mixed [third-party]:**

| Source | Model and setup | Result |
|---|---|---|
| [Randomized YaRN paper](https://arxiv.org/html/2606.23687) | Qwen2.5-7B, native 32K, YaRN at inference only | MRCR fell 38.9 to 34.6 (4-8K), 36.5 to 30.2 (8-16K), 46.5 to 31.9 (16-32K) |
| Same paper | Olmo3-7B, and BABILong for both models | roughly flat or mixed |
| [YaRN paper](https://arxiv.org/html/2309.00071v3) | Llama 2 7B, factor 2, no fine-tuning | perplexity about 0.03 worse (figures via a page summary, not checked in the PDF) |
| [sglang #6030](https://github.com/sgl-project/sglang/issues/6030) | Qwen3-32B and 30B-A3B, factor 4 | one user reports "endless looping" on short prompts, less at lower factors; no numbers |

The MRCR result matters most: a Qwen model lost up to 15 points inside its own window on a task that resembles finding the right earlier item in a long history. It is a different architecture, and the paper text I read does not state the factor. I found no measurement for Qwen3.6 or for factor 4.

**These loops also occur without any sign of YaRN [third-party].** Users report endless reasoning on Qwen3.6-35B-A3B in [several](https://huggingface.co/Qwen/Qwen3.6-35B-A3B/discussions/19) [threads](https://huggingface.co/Qwen/Qwen3.6-35B-A3B/discussions/20), one of them in BF16. None mentions YaRN either way. Removing it may not cure the problem.

## 4. Why these numbers

### Quality by length

- **Retrieval drops past 128K inside the native window [third-party].** A [comparison table](https://huggingface.co/internlm/Sage-Evolve-35B) lists Qwen3.6-35B-A3B at 91.5 on MRCR v2 up to 128K and 65.9 at 128K-256K. RULER barely moves (97.3 to 96.6). The table comes from a competing fine-tune's authors and repeats some values across models, so treat it as indicative.
- **Coding declines with length on other models [third-party].** In [LongCodeBench](https://arxiv.org/html/2505.07897v2), Claude 3.5 Sonnet fell from 29% at 32K to 3% at 256K. Gemini 2.5 Pro held at 22-25% through 256K, then fell to 7% at 1M. No Qwen3 model was tested.
- **Qwen's own coding scores used a 200K window [source].** The card's SWE-bench results were run that way. I found no coding result for this model above 262k.
- **The lower bound is 128K [source].** The card advises at least that "to preserve thinking capabilities".

Compacting at 170,000 stays above that floor and within the 200K regime Qwen tested. All three capped turns (187k, 229k, 376k) were above it, as were 10 of the main session's 12 runaways. I picked the number after seeing that session, so this is consistent with the data, not proof.

### How opencode behaves (2.7.0) [source]

- It compacts at `limit.context` minus 15%, with at least 16,000 tokens kept free. Past sessions on the 65,536 profile fit this: they compacted at about 49k.
- At the 1M profile's 1,010,000 it would compact at 858,500, so **compaction is effectively off**.
- It also shrinks the requested output to fit its own window. At the 170,000 trigger about 28,000 output tokens remain under a 200,000 limit, slightly under the 32,768 cap.

| `limit.context` | Compacts at | Turns between compactions, at this session's 1.5k tokens per turn [inferred] |
|---|---|---|
| 150,000 | 127,500 | about 70 |
| **200,000** | **170,000** | **about 95** |
| 262,144 | 222,823 | about 130 |
| 524,288 | 445,645 | about 285 |
| 1,010,000 | 858,500 | about 560 |

`clients/README.md` says a limit below the served context makes opencode "compact over and over". The data points to another cause. With the 32,768 template, compaction triggered at about 16.8k while the base prompt was already about 15.9k, giving 84 compactions in 94 turns. At 200,000 there is about 145k of working room.

### Memory, concurrency and speed

Memory does not decide this. The KV pool is 94.64 GiB, or 4.88 full contexts at 1,010,000 tokens **[measured]**:

| Window | Full-length requests that fit [computed] | Limit in practice |
|---|---|---|
| 262,144 | 18.8 | `--max-num-seqs 3` |
| 524,288 | 9.4 | `--max-num-seqs 3` |
| 1,010,000 | 4.88 | `--max-num-seqs 3` |

Time does favor shorter contexts **[measured, from the profile]**:

| Prompt | First token, nothing cached | Decode, 1 agent |
|---|---|---|
| 58k | 1.8 s | 197 tok/s |
| 250k | 12 s | 167 tok/s |
| 500k | 40 s | 130 tok/s |
| 1M | 137 s | 94 tok/s |

- Prefix caching hides most of this. In the main session the median first token was 0.6 s under 96k and 1.6 s at 262k-350k, then 7.0 s above 350k. Other sessions were active by then, so length is not the only cause.
- A cache miss stalls every agent, because prefill is serialized. A 262,144 window limits that stall to roughly 12 s, against 54 s seen at 591k.

### Output limit

Keep 32,768 for both. It is the card's recommendation for most queries, and thinking counts against it. One earlier Coder-Next tool call legitimately used 32,717 tokens, so 16,384 would have cut it off. The card's 81,920 is meant for competition-style problems. Here it would let a loop run about 2.5 times longer.

## 5. Why not the alternatives, and why the modes match

| Option | For | Against | Verdict |
|---|---|---|---|
| **Native server, client at 200,000** | trained positions; compaction actually runs | more compactions; small `pc` change | **Recommended** |
| Native server, client at 262,144 | no `pc` change | compacts at 223k, so the capped turn at 187k would still have happened | Fallback |
| Factor 2, 524,288 | milder than factor 4; room for one very large input | changes the same 17 frequencies; coding quality untested; up to 40 s stalls | Opt-in only |
| Factor 4, 1,010,000 | no compaction; single-fact recall worked at every size | the vendor's warning applies to every prompt; coding quality untested; 137 s stalls | Opt-in only |
| Native server capped at 200,000 | no `pc` change | compacts at the same point with no server room if opencode underestimates a prompt | No |

### Should deep thinking get a different window?

There are fair arguments each way. Planning reads many files and thinks longer, which suggests more room. Long thinking is also what ran away at high context, which suggests less. I recommend equal limits for three reasons:

1. **The modes are the same today.** Qwen3.6's chat template has no `reasoning_effort` switch **[source]**. All 754 turns on this profile used `qwen`, so there is no `qwen-plan` data to justify a difference.
2. **Switching would force a compaction.** opencode applies the limit of the current model. With a larger planning limit, moving a 190k session from `qwen-plan` to `qwen` would summarize the plan just before it is carried out.
3. **The window is the wrong control.** Deep thinking needs more thinking per turn, not more history. Thinking budgets can differ per alias without side effects.

Revisit this if the served model starts acting on `reasoning_effort`, as Qwen3.8 does.

## 6. The direct control: a thinking budget

vLLM 0.19.1 supports a per-request `thinking_token_budget` that forces the thinking block closed **[source]**. It needs `--reasoning-config` on the server, and the gateway hook could set the value per alias. Suggested starting values **[inferred]**:

| Alias | Budget | Basis |
|---|---|---|
| `qwen` | 8,192 | over twice the largest non-runaway block in the main session (3,561) |
| `qwen-plan` | 24,576 | leaves 8,192 of the output limit for the answer |

This would make the two aliases differ in practice. It is outside this question and untested here. An [SGLang bug report](https://github.com/sgl-project/sglang/issues/25536) says budgets were not enforced for Qwen3.6 on that server, so check it on vLLM first.

Sampling deserves a look too. The card pairs temperature 1.0 with presence penalty 1.5, or 0.6 with 0.0 for precise coding, and says a penalty of 0 to 2 can reduce endless repetition. The model's default config sets temperature 1.0 and no penalty, which matches neither. I did not confirm what opencode sends.

## 7. Adversarial section: the case against this

**"The runaways came from the replay bug. It is fixed, so keep 1M."**
This is the strongest objection, and the data partly supports it: runaways did not increase past 262k. But it argues only that YaRN may be innocent. Keeping 1M also needs a benefit, and there is none on record for coding above 262k. The costs are known: compaction never runs, and cache misses stall everyone. *The recommendation survives, but "YaRN caused it" does not.*

**"Compaction loses information. The long window avoids that."**
True, and I have no measurement of how much a summary by this model loses. If its summaries are poor, compacting every 95 turns could hurt more than a long context. In favor of compaction: 170 automatic compactions in two Coder-Next sessions covered 3,715 turns of work, though I did not judge their quality. *This is the most likely way the 200,000 choice is wrong. It would favor 262,144, not YaRN.*

**"200,000 is fitted to one session."**
Correct. The independent support is Qwen's 200K test window and the third-party MRCR drop. Neither identifies 200,000 as a threshold, and 180,000 or 220,000 would be as defensible. *It survives as a reasonable default, not as a measured optimum.*

**"Then go lower, to 128K, where MRCR is still 91.5."**
A 150,000 limit compacts at 127,500. That sits at the card's minimum, and replayed thinking now takes part of the window. Only 2 of the main session's 12 runaways fell between that point and 170,000, and both ended on their own. *Close call. Move here if runaways continue on the native window.*

**"Some tasks really need more than 262k."**
Possibly: one huge log, or a whole-repository read. The `-1m` profile stays available for them. An agent can usually search and read in parts. *Survives.*

**"Switching costs more than it saves."**
It takes one restart (about 10 minutes) and compacting the long sessions first. *Survives, but pick a quiet moment.*

## 8. Open questions and the cheapest experiments

**Unproven:** whether YaRN contributes to the runaways, whether the replay fix cures them, whether 200,000 beats 262,144, and how good this model's compaction summaries are.

**Step 1, no extra GPU cost: watch the current server.** YaRN is still on and the replay fix is now live, so the bug is the only thing that changed. Count turns with 5,000 or more reasoning tokens above 130k. The earlier share was 12 in 255 (4.7%), so about 65 clean turns would start to suggest the fix helped. Use several sessions, because one task can dominate.

**Step 2, about 1 to 1.5 GPU-hours, roughly $6 to $9 [estimate]: replay the same prompts.** This is the test that settles YaRN's share.

1. Rebuild the prompts just before the runaways at 131k, 187k and 229k from the opencode database.
2. Sample each 20 times at the production sampling settings, with output capped at 12,288 tokens.
3. Run with and without replayed thinking. That is a per-request switch.
4. Do this on the current YaRN server, then on one native launch.
5. Compare the share of samples with 5,000 or more reasoning tokens.

| Result | Meaning |
|---|---|
| Native clearly lower than YaRN | YaRN contributed; native is confirmed |
| Equal, and replay lowers both | the bug was the cause; native still wins on cost and stalls |
| Equal and high everywhere | it is the model; the thinking budget matters most |

With 60 samples per arm, this detects a large effect (about 20% against 5%), not a small one.

**Step 3, only if step 2 is unclear:** the fixed coding-task set in `PLAN_qwen4.md`, Test 5, with a native 3.6 arm added at 58k and 200k.

## 9. Limits of this analysis

- No experiment was run. The session data is observational and dominated by one session.
- I did not read the runaway text for meaning, only its length and repetition.
- opencode behavior was read from the v2.7.0 source and docs. Only the 65,536 and 32,768 cases were checked against real sessions.
- The third-party benchmark numbers were not reproduced.
