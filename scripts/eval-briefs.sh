#!/usr/bin/env bash
set -euo pipefail

# Measures whether reasoning effort (stage a) and briefs (stage b) change what Qwen gets done on past commits of
# this repo. Needs the cluster and gateway already up. It never starts or stops the cluster.
usage() {
  echo "usage: $0 [--dry-run] a | b <qwen|qwen-medium|qwen-plan>" >&2
  echo "  a: the bare request at qwen, qwen-medium and qwen-plan" >&2
  echo "  b: a Qwen-written and a Claude-written brief, implemented at the given alias" >&2
  exit 2
}
dry=false
if [[ ${1-} == --dry-run ]]; then dry=true; shift; fi
stage=${1-} effort=${2-}
case "$stage" in
  a) [[ $# == 1 ]] || usage ;;
  b) [[ $# == 2 && ( $effort == qwen || $effort == qwen-medium || $effort == qwen-plan ) ]] || usage ;;
  *) usage ;;
esac

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
briefs=$repo/scripts/eval-briefs                 # the Claude-written briefs: <commit>.md, or <commit>-1.md, -2.md
plans=$HOME/.opencode/plan                       # the only directory OpenCode's plan agent may write
config=${EVAL_CONFIG:-$HOME/.config/portable-cluster/opencode.json}  # written by pc up, with the served context
results=${EVAL_RESULTS:-$repo/eval-results.tsv}
reps=${EVAL_REPS:-2}
jobs=4                                           # the server takes four sequences (--max-num-seqs 4)
cap=${EVAL_RUN_CAP:-1200}                        # seconds per model run
limit=${EVAL_LIMIT:-14400}                       # seconds for the whole script; later runs are recorded as skipped

# "<commit> <its test files>". A run starts from the commit's parent with the commit subject as the request, and
# is scored by the commit's own test files, copied in after the run.
tasks='060dd81 tests/test_gateway_hook.sh
0a2026c tests/test_gateway_hook.sh
0e61b66 tests/test_pc.sh
95a05bb tests/test_pc.sh
90f96a7 tests/test_pc.sh'
if [[ -n ${EVAL_TASKS-} ]]; then
  tasks=$(grep -E "^(${EVAL_TASKS// /|}) " <<<"$tasks") || { echo "eval-briefs: EVAL_TASKS matches no task" >&2; exit 1; }
fi

for tool in git jq opencode timeout litellm; do
  command -v "$tool" >/dev/null || { echo "eval-briefs: $tool is not on PATH" >&2; exit 1; }
done

found=()
brief_files() {  # sets found to <dir>/<name>.md, or to the numbered <dir>/<name>-N.md
  local f
  found=()
  for f in "$1/$2.md" "$1/$2"-[0-9].md; do
    if [[ -f $f ]]; then found+=("$f"); fi
  done
}

join_briefs() {  # several numbered briefs become one prompt
  local f
  if (( $# > 1 )); then
    printf 'Implement these %s briefs in order. Finish the check of one before you start the next.\n\n' "$#"
  fi
  for f in "$@"; do cat "$f"; printf '\n'; done
}

# Repetition is the outer loop, so a run that hits the time limit loses whole repetitions, not whole tasks.
matrix=()
for ((rep = 1; rep <= reps; rep++)); do
  while read -r sha _; do
    if [[ $stage == a ]]; then
      for model in qwen qwen-medium qwen-plan; do matrix+=("bare $model $sha $rep"); done
    else
      matrix+=("qwen-brief $effort $sha $rep" "claude-brief $effort $sha $rep")
    fi
  done <<<"$tasks"
done

problems=0
problem() { echo "eval-briefs: $*" >&2; problems=1; }
while read -r sha tests; do
  git -C "$repo" rev-parse -q --verify "$sha^{commit}" >/dev/null || { problem "no commit $sha"; continue; }
  git -C "$repo" rev-parse -q --verify "$sha^" >/dev/null || problem "$sha has no parent"
  for f in $tests; do
    git -C "$repo" cat-file -e "$sha:$f" 2>/dev/null || problem "$sha has no $f"
  done
  if [[ $stage == b ]]; then
    brief_files "$briefs" "$sha"
    (( ${#found[@]} )) || problem "no Claude-written brief for $sha in $briefs"
  fi
done <<<"$tasks"
models=$(jq -r '.provider["portable-cluster"].models | keys | join(" ")' "$config" 2>/dev/null) || models=
plan_model=$(jq -r '.agent.plan.model // ""' "$config" 2>/dev/null) || plan_model=
config_problems=
for model in qwen qwen-medium qwen-plan; do
  [[ " $models " == *" $model "* ]] || config_problems+="$config has no model $model. "
done
[[ $plan_model == portable-cluster/qwen-plan ]] || config_problems+="$config does not pin agent.plan.model. "
if [[ -n $config_problems ]]; then
  # pc up rewrites this file from clients/opencode.json, so a dry run before the next pc up only warns.
  if $dry; then echo "eval-briefs: warning: ${config_problems}Run ./pc up first." >&2
  else problem "${config_problems}Run ./pc up first."; fi
fi

work=$(mktemp -d "${TMPDIR:-/tmp}/pc-eval-briefs.XXXXXX")
worktrees=()
pids=()
cleanup() {
  local wt
  for wt in ${worktrees[@]+"${worktrees[@]}"}; do
    git -C "$repo" worktree remove --force "$wt" 2>/dev/null || true
  done
  git -C "$repo" worktree prune
  if $dry; then rm -rf -- "$work"; return; fi
  printf 'Results: %s\nLogs, briefs and diffs: %s\n' "$results" "$work"
  printf 'The cluster is still up and billing. Run ./pc down now unless you are starting the next stage.\n'
}
trap cleanup EXIT
trap 'kill ${pids[@]+"${pids[@]}"} 2>/dev/null || true; wait; exit 130' INT TERM HUP

if $dry; then
  while read -r sha tests; do
    if git -C "$repo" worktree add --detach -q "$work/$sha" "$sha^" 2>/dev/null; then
      worktrees+=("$work/$sha")
    else
      problem "could not make a worktree of $sha^"
    fi
  done <<<"$tasks"
  printf '%s runs, %s at a time, %ss cap each, %ss limit in all. Results would go to %s\n' \
    "${#matrix[@]}" "$jobs" "$cap" "$limit" "$results"
  printf '%-3s %-12s %-11s %-8s %-3s %-8s %-27s %s\n' '#' arm model task rep parent tests request
  for i in "${!matrix[@]}"; do
    read -r arm model sha rep <<<"${matrix[$i]}"
    case "$arm" in
      bare) request=$(git -C "$repo" log -1 --format=%s "$sha") ;;
      qwen-brief) request="brief by the plan agent for: $(git -C "$repo" log -1 --format=%s "$sha")" ;;
      claude-brief) brief_files "$briefs" "$sha"; request="${found[*]#"$repo/"}" ;;
    esac
    printf '%-3s %-12s %-11s %-8s %-3s %-8s %-27s %s\n' "$((i + 1))" "$arm" "$model" "$sha" "$rep" \
      "$(git -C "$repo" rev-parse --short "$sha^")" "$(grep "^$sha " <<<"$tasks" | cut -d' ' -f2-)" "$request"
  done
  (( problems == 0 )) || exit 1
  echo 'Dry run passed: every commit, parent worktree, test file and brief resolves. No model was called.'
  exit 0
fi

(( problems == 0 )) || exit 1
: "${LITELLM_MASTER_KEY:?Export LITELLM_MASTER_KEY before running the eval}"
export LITELLM_MASTER_KEY
base=$(jq -r '.provider["portable-cluster"].options.baseURL' "$config")
served=$(curl -q --noproxy '*' --silent --max-time 10 -H "Authorization: Bearer $LITELLM_MASTER_KEY" "$base/models" |
  jq -r '[.data[].id] | join(" ")') || served=
for model in qwen qwen-medium qwen-plan; do
  [[ " $served " == *" $model "* ]] || { echo "eval-briefs: the gateway at $base does not serve $model" >&2; exit 1; }
done

export OPENCODE_CONFIG="$config" OPENCODE_CONFIG_DIR= OPENCODE_CONFIG_CONTENT=
export OPENCODE_DISABLE_PROJECT_CONFIG=true OPENCODE_DISABLE_AUTOUPDATE=true OPENCODE_DISABLE_MODELS_FETCH=true
export NO_PROXY=127.0.0.1 no_proxy=127.0.0.1
unset HC_TERMINAL_ID  # or the agent follows the home instructions to start hc subagents
# The runs see the brief skill from this checkout, whether or not it is linked into the home directory.
mkdir -p "$work/config/opencode/skills" "$work/bin" "$plans"
ln -s "$repo/clients/skills/brief" "$work/config/opencode/skills/brief"
# A request about pc can tempt the agent to run ./pc up or ./pc down on the real cluster. pc needs sky for both.
printf '#!/bin/sh\necho "sky is disabled during the eval" >&2\nexit 1\n' >"$work/bin/sky"
chmod +x "$work/bin/sky"

child=
oc_status=
# Sets oc_status. Call it without $(...), which would hide child from the worker's trap.
oc() {  # oc <id> <dir> <opencode run arguments>: one capped model run, events in $work/<id>.jsonl
  local id=$1 dir=$2 status=0
  shift 2
  (cd "$dir" && PATH="$work/bin:$PATH" XDG_CONFIG_HOME="$work/config" XDG_DATA_HOME="$work/$id/data" \
    XDG_STATE_HOME="$work/$id/state" exec timeout --kill-after=10s "$cap" \
    opencode run --standalone --auto --format json "$@" >"$work/$id.jsonl" 2>"$work/$id.stderr") &
  child=$!
  wait "$child" || status=$?
  child=
  if jq -Re 'fromjson? | select(.type == "error")' "$work/$id.jsonl" >/dev/null; then status=1; fi
  case "$status" in 0) oc_status=ok ;; 124|137) oc_status='timeout' ;; *) oc_status=error ;; esac
}

metrics() {  # turns, input tokens and output tokens (thinking included) summed over turns, tab-separated
  jq -R 'fromjson? | select(.type == "step_finish") | .part.tokens' "$1" 2>/dev/null |
    jq -rs '[length, (map(.input + .cache.read) | add // 0), (map(.output + .reasoning) | add // 0)] | @tsv'
}

run_one() {  # one line of the matrix
  local arm=$1 model=$2 sha=$3 rep=$4 id="$stage-$1-$2-$3-$4"
  local wt="$work/$id.wt" subject prompt result=fail start secs=0 f tests
  local run=$'0\t0\t0' plan=$'0\t0\t0\t0'
  record() {
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$(date -u +%FT%TZ)" "$stage" "$arm" "$model" "$sha" "$rep" \
      "$1" "$2" "$run" "$secs" "$plan" >>"$results"
    printf '%s %s %s\n' "$1" "$2" "$id"
  }
  if (( SECONDS >= limit )); then record skipped limit; return; fi
  subject=$(git -C "$repo" log -1 --format=%s "$sha")
  tests=$(grep "^$sha " <<<"$tasks" | cut -d' ' -f2-)
  case "$arm" in
    bare) prompt=$subject ;;
    claude-brief) brief_files "$briefs" "$sha"; prompt=$(join_briefs "${found[@]}") ;;
    qwen-brief)
      rm -f "$plans/pc-$id-brief.md" "$plans/pc-$id-brief"-[0-9].md
      start=$SECONDS
      # No --model: the plan agent runs on the model the config pins for it.
      oc "$id.plan" "$wt" --agent plan "Load the \`brief\` skill and apply it to: $subject
You cannot ask questions. Write the brief to $plans/pc-$id-brief.md."
      plan="$(metrics "$work/$id.plan.jsonl")"$'\t'"$((SECONDS - start))"
      brief_files "$plans" "pc-$id-brief"
      if (( ${#found[@]} == 0 )); then record fail "no-brief-$oc_status"; return; fi
      prompt=$(join_briefs "${found[@]}")
      mv "${found[@]}" "$work/"
      ;;
  esac
  start=$SECONDS
  oc "$id" "$wt" --model "portable-cluster/$model" "$prompt"
  secs=$((SECONDS - start))
  run=$(metrics "$work/$id.jsonl")
  git -C "$wt" add -A && git -C "$wt" diff --cached "$sha^" >"$work/$id.diff"
  for f in $tests; do git -C "$repo" show "$sha:$f" >"$wt/$f"; done
  if (cd "$wt" && for f in $tests; do timeout 300 bash "$f" || exit 1; done) >"$work/$id.score" 2>&1; then
    result=pass
  fi
  record "$result" "$oc_status"
}

[[ -s $results ]] || printf 'time\tstage\tarm\tmodel\ttask\trep\tresult\trun\tturns\ttokens_in\ttokens_out\twall_s\tplan_turns\tplan_tokens_in\tplan_tokens_out\tplan_wall_s\n' >"$results"
# Worktrees are made one at a time here: parallel git worktree add calls contend for the repository lock.
for line in "${matrix[@]}"; do
  read -r arm model sha rep <<<"$line"
  wt="$work/$stage-$arm-$model-$sha-$rep.wt"
  git -C "$repo" worktree add --detach -q "$wt" "$sha^"
  worktrees+=("$wt")
done
printf '%s runs, %s at a time. Logs: %s\n' "${#matrix[@]}" "$jobs" "$work"
for ((w = 0; w < jobs; w++)); do
  (
    trap 'if [[ -n $child ]]; then kill "$child" 2>/dev/null; wait "$child"; fi; exit 143' INT TERM HUP
    for i in "${!matrix[@]}"; do
      mkdir "$work/claim.$i" 2>/dev/null || continue  # another worker has this row
      # shellcheck disable=SC2086
      run_one ${matrix[$i]} || echo "eval-briefs: run ${matrix[$i]} did not finish" >&2
    done
  ) &
  pids+=("$!")
done
wait
