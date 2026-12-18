---
name: verify-issues
description: Prove or disprove each item in a list of claimed issues (bugs, defects, review findings, audit items, research "defects", plan risks) by dispatching Sonnet agents to gather hard evidence from the code, git history, tests, and the read-only polyarb DB, then re-print the list with verdicts and rewrite the source file if the list came from one. Use whenever the user asks to verify, confirm, prove, double-check, fact-check, or "make sure these are real" for a set of findings, e.g. "dispatch an agent to prove each of these issues exists", "are these review findings real?", "check the defects in RESEARCH_next_focus.md", "refresh the list with what's actually true", even if they don't say "verify".
---

# Verify issues

The list being checked was usually written by another agent or a review pass, and such lists mix
real defects with plausible-sounding guesses, stale claims (already fixed on `main`), and
misattributed ones (right symptom, wrong cause). The goal is a list the user can act on: every item
either backed by evidence a reader can re-check, or visibly marked as unproven.

## 1. Pin down the list

- Find the list: the most recent issue list in the conversation, or the file/section the user
  names. Note the source path and line range if it came from a file — step 4 rewrites it.
- Number the items exactly as the source does (keep its IDs, e.g. F1–F5, so the user can match
  them). Don't merge, split, or drop items yet; that's the verifier's call with evidence.
- Record the repo state the claims refer to: branch, `git rev-parse --short HEAD`, and which
  worktree. A claim about branch `twin-quality` checked against `main` proves nothing.

## 2. Dispatch Sonnet verifiers

Use the Agent tool with `model: "sonnet"` (CLAUDE.md's default for implementing/fix agents; effort
medium unless the user says otherwise). Split by list size:

- **≤ 8 items:** one agent, all items.
- **More:** batches of ~6, grouped by area (same files/subsystem in one batch so the agent reads
  each file once). Send all batch agents in one message so they run in parallel.

Each agent gets the brief below, filled in. Don't include your own opinion of which items are
real — an agent handed a hypothesis tends to confirm it.

> Verify each claimed issue below in the polyarb repo at `<worktree path>`, branch `<branch>` @
> `<sha>`. Read CLAUDE.md first. For each item, decide whether it is real **in this tree**, and prove
> it.
>
> Evidence that counts, strongest first: a failing test or command you ran (paste the command and
> the relevant output lines); a DB query via the read-only `polyarb` MCP tools (`query_sql`,
> `get_market`, `get_cluster`…; call `sync_status` before heavy queries, filter before counting)
> with the result; exact `file:line` quotes showing the defect and the path that reaches it;
> `git log -S`/`git blame` showing when it was introduced or fixed. "The code looks like it would…"
> is not evidence on its own — trace the caller or run it.
>
> Rules: read-only. Don't edit tracked files, don't apply migrations, don't run anything that spends
> money (LLM calls, `classify-edges` without `--dry-run`), don't write to the live DB. Scratch
> scripts go in `<scratchpad>`. Integration tests that create a throwaway DB are fine.
>
> For each item return:
> - `id`: as given
> - `verdict`: CONFIRMED (reproduced) | PARTLY (real but the description is wrong in scope, cause,
>   or severity) | NOT REPRODUCED (you looked where it would show and it doesn't) | ALREADY FIXED
>   (give the commit) | UNVERIFIABLE (say exactly what blocked you: data missing, needs spend, needs
>   a migration)
> - `evidence`: commands/queries + output excerpts, `file:line` refs
> - `corrected`: one or two sentences describing the issue as it actually is (blank if NOT
>   REPRODUCED)
> - `severity`: your estimate, with one line of why
> - Any new issue you tripped over while checking, marked NEW, with the same evidence bar.
>
> Items:
> `<numbered list, verbatim from the source>`

## 3. Check the verifiers' work

Spot-check before believing: for each CONFIRMED and each NOT REPRODUCED, open at least one cited
`file:line` or re-run one cited query and make sure it says what the agent claims. A NOT
REPRODUCED that only grepped and found nothing is weak — say so or re-dispatch that item. If two
batches disagree about a shared root cause, resolve it yourself with one targeted check.

## 4. Refresh the list

**In chat**, re-print the whole list in its original order:

| ID | Verdict | Issue (corrected) | Evidence |
|----|---------|-------------------|----------|

Strike through NOT REPRODUCED / ALREADY FIXED descriptions (`~~old text~~`) rather than deleting
them, so the user sees what was dropped. Put NEW items at the end. Under the table, two or three
lines: how many held up, the most important correction, and anything UNVERIFIABLE with what would
unblock it (spend, data, a migration — those are user decisions per CLAUDE.md).

**If the list came from a file**, rewrite that section in place with the same content: keep IDs and
order, update each item's text to the corrected version, add a `Verified <date> @ <sha>: <verdict>
— <evidence pointer>` line under it, strike rather than delete disproven items. Edit only that
section. If the file is in another worktree or is a plan another session is executing (see
CLAUDE.md and the shared-worktree note: check `ps`/ListAgents if unsure), ask before editing.
Never commit; tell the user the file changed.
