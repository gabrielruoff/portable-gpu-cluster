---
name: brief
description: Turn a one-line coding request into a short implementation brief in ~/.opencode/plan/, after reading the repository. Use only when the user types /brief or asks for a brief of a request.
---

# Brief

Write a brief for the request: a short file that another agent receives as its whole prompt. That agent has not seen this conversation and knows nothing you do not write down. Do not make the change yourself.

## Steps

1. Read the repository until you can fill in every field of the format below. Open every file you will name. Find a command in the repository that checks the change (a test script, a linter, a build) and open the file that defines it.
2. If something you need is in neither the request nor the repository, ask the user. Ask at most three questions, all in one message, then wait for the answers. If you cannot ask (a headless run, or the request says not to ask), choose the most likely answer and write it under `Assumptions` in the brief.
3. If the change needs more than about three files, or more than one behaviour, write several briefs. Each covers one behaviour, and they are done in number order.
4. Write the brief to `~/.opencode/plan/<slug>.md`. `<slug>` is two to five lowercase words from the request, joined by hyphens. Several briefs are `<slug>-1.md`, `<slug>-2.md`, and so on. If the request names the file to write, use that name in place of `<slug>.md`. Write nowhere else.
5. Reply with the path of each file you wrote and any assumptions you made. Then stop.

## Format

Every brief is this file, with each `<...>` replaced. Keep the first line and the five headings exactly. Aim for under 40 lines.

```markdown
Implement this brief. Change only what it describes.

# <short title>

## Goal and why
<One or two sentences: what must be true when the work is done, and why it is wanted.>

## Where
- `<path from the repository root>`: <the function, section or key that changes>

## Change
<The smallest change that reaches the goal. Say what the code must do afterwards. Use the exact names, keys and values you read in the files.>

## Don't touch
- <a nearby file or behaviour that must stay as it is>

## Check and stop
After your last edit, run `<command>` from the repository root and paste its output. If it fails because of your change, fix the change and run it again. When it passes, stop.

## Assumptions
- <a choice you made because you could not ask. Leave this section out if there are none.>
```

## Rules

- Name a path only if you opened it in this session. This covers `Where`, `Don't touch` and the check command. If the change needs a new file, say so and name the existing file you modelled it on.
- If tests or documents must change for the check to pass or to stay true, list them under `Where`.
- The check command must already exist in the repository. Do not invent one, and do not write a new test as the check.
- If the check can fail for a reason that is not the change (it needs a running service, a key, the network), say so in `Check and stop`.
- Choose the smallest change that is sufficient. Leave out refactors, extra options and clean-ups the request did not ask for.
- State facts and requirements only. Give no advice on method: nothing like "think step by step", "explore first", "consider alternatives" or "be careful". The agent's harness already supplies that, and such lines cost reasoning without improving the result.
- Do not paste large blocks of code. A name and one sentence is enough.
