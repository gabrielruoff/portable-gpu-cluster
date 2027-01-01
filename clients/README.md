# Portable Cluster clients

The local LiteLLM gateway serves `qwen` at `http://127.0.0.1:4000`. In Bash or Zsh, load the client key from your Portable Cluster env file.

```sh
LITELLM_MASTER_KEY="$(. "$HOME/.config/portable-cluster/env" && printf '%s' "${LITELLM_MASTER_KEY:?}")" &&
  export LITELLM_MASTER_KEY
```

## OpenCode

`pc up` writes `~/.config/portable-cluster/opencode.json` from the [opencode.json](opencode.json) template, with `limit.context` set to the profile's `CLIENT_CONTEXT`, or its `MAX_MODEL_LEN` when it sets none. OpenCode compacts against that limit. A profile sets a lower `CLIENT_CONTEXT` to compact before the model's quality drops; a limit close to the size of the base prompt makes OpenCode compact over and over. From the project you want to edit, run `OPENCODE_CONFIG="$HOME/.config/portable-cluster/opencode.json" opencode --standalone`. The config already selects `portable-cluster/qwen`. The Plan agent is pinned to `portable-cluster/qwen-plan` (deep thinking), so switching to Plan switches the effort; `portable-cluster/qwen-medium` is in the model selector (`/models`). All three run on the same served model, so switching needs no `pc up`. `--standalone` makes OpenCode use your shell's environment (`LITELLM_MASTER_KEY`) instead of the background service. To use it from a plain `opencode` (and resume sessions with `opencode -c`), merge the `portable-cluster` provider into `~/.config/opencode/opencode.json` with `"apiKey": "{file:~/.config/portable-cluster/litellm_key}"` and write the key to that file with mode 600, because the background service does not see your shell's `LITELLM_MASTER_KEY`. Once the provider is there, `pc up` also adds the three models to it and updates their `limit.context`; run `opencode service restart` afterwards so the background service loads the change. `pc up` edits the file in place, so a symlinked config stays a link. It cannot read comments or trailing commas, so for an `opencode.jsonc` or a commented file it prints a warning and you set `limit.context` by hand. Without it, a session started with `--standalone` must be resumed with `--standalone`, or it fails with "portable-cluster/qwen is not available in this session's location". The snippet uses the provider format accepted by OpenCode 2.6.4.

With LiteLLM and the GPU already running, run `scripts/e2e-opencode.sh` from the repo root. It starts three independent OpenCode Plan sessions in parallel. Each reads a different file in this repo and returns a summary. The script prints the log directory and exits unsuccessfully if any session fails its read or response check.

Run `tests/test_clients.sh` to parse the snippets and check Bash syntax. It uses the macOS Ruby YAML parser and jq. If port 4000 responds, the test also sends one OpenCode prompt through LiteLLM.

### Briefs

Qwen does better work from a request that names the files, the check command and what is out of scope than from one line. The [brief](skills/brief/SKILL.md) skill turns a one-line request into such a brief after reading the repository.

1. In OpenCode, run `/brief <request>`. The command selects the Plan agent, which reads the repository and writes `~/.opencode/plan/<slug>.md`, the only directory the Plan agent's write tool accepts. It may ask up to three questions first.
2. Read the brief and correct it.
3. Start a new Build session with `Do ~/.opencode/plan/<slug>.md`. The brief ends with its own check and stop rule. There is no command for this step: headless `opencode run` does not expand slash commands, and there the brief itself is the prompt (`opencode run ... "$(cat ~/.opencode/plan/<slug>.md)"`).

From Claude Code, `/brief <request>` loads the same skill, so Claude writes the brief and Qwen implements it. Use this for work Qwen plans badly.

Link the skill and the command into your home directory once, from the repo root. OpenCode reads `~/.claude/skills` too, so one skill link serves both tools, and OpenCode 2.7.0 follows both links.

```sh
mkdir -p ~/.claude/skills ~/.config/opencode/command
ln -s "$PWD/clients/skills/brief" ~/.claude/skills/brief
ln -s "$PWD/clients/command/brief.md" ~/.config/opencode/command/brief.md
```

A plain `opencode` reads `~/.config/opencode/opencode.json`, not the file `pc up` writes, so pin the Plan agent there as well. This rewrites the file without comments, and needs plain JSON:

```sh
tmp=$(mktemp) &&
  jq '.agent.plan.model = "portable-cluster/qwen-plan"' ~/.config/opencode/opencode.json > "$tmp" &&
  cat "$tmp" > ~/.config/opencode/opencode.json && opencode service restart
rm -f "$tmp"
```

`scripts/eval-briefs.sh` measures whether this helps, on five past commits of this repo scored by each commit's own tests. `scripts/eval-briefs.sh --dry-run a` prints the run matrix without calling the model. Stage `a` runs the bare request at `qwen`, `qwen-medium` and `qwen-plan`; stage `b <alias>` runs a Qwen-written and a Claude-written brief ([eval-briefs/](../scripts/eval-briefs)) at that alias. It needs the cluster up and bills GPU time for about four hours a stage; it never starts or stops the cluster, so run `./pc down` afterwards.

## Zed

Merge [zed-settings.json](zed-settings.json) into `~/.config/zed/settings.json` and select **Qwen** under **portable-cluster** in the Agent Panel. In Zed's provider settings, enter the value of `LITELLM_MASTER_KEY` for that provider. Zed can also read it from `PORTABLE_CLUSTER_API_KEY` when that variable is set in the Zed process environment. [Zed API access](https://zed.dev/docs/ai/use-api-access)

## Continue

Copy [continue-config.yaml](continue-config.yaml) to `~/.continue/config.yaml`, or append its Qwen entry to your existing `models` list. Start the editor with `LITELLM_MASTER_KEY` in its environment, or set `LITELLM_MASTER_KEY` in the private `~/.continue/.env` file. Reload the config and select **Qwen**. [Continue config reference](https://docs.continue.dev/reference)

## Aider

Place [.aider.conf.yml](.aider.conf.yml) in your home or project directory, or pass its location with `--config`. From the project you want to edit, run the following with the path to the snippet. [Aider OpenAI-compatible setup](https://aider.chat/docs/llms/openai-compat.html)

```sh
OPENAI_API_KEY="$LITELLM_MASTER_KEY" aider --config /path/to/portable-cluster/clients/.aider.conf.yml
```

## Claude Code and Anthropic-compatible clients

Leave [claude-code.sh](claude-code.sh) in `clients/` and invoke it with its full path from the project you want to open. It sets `ANTHROPIC_BASE_URL` to the gateway root so Claude Code can append `/v1/messages`, sets the model to `qwen`, and maps `LITELLM_MASTER_KEY` to the bearer token in `ANTHROPIC_AUTH_TOKEN`. Use the same variables for other Anthropic-compatible clients that support them. [Claude Code gateway setup](https://code.claude.com/docs/en/llm-gateway-connect)

```sh
/path/to/portable-cluster/clients/claude-code.sh
```
