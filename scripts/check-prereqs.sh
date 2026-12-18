#!/usr/bin/env bash
# Check credentials and quotas without changing cloud or tailnet settings.
set +x
set -uo pipefail

failed=0
fail() {
    printf 'FAIL  %s\n' "$*" >&2
    failed=1
}

env_file="$HOME/.config/portable-cluster/env"
printf '\n== Local configuration ==\n'
if [[ -r "$env_file" && -f "$env_file" ]]; then
    for key in VLLM_API_KEY TS_AUTHKEY HF_TOKEN LITELLM_MASTER_KEY; do
        # Read literal KEY=VALUE data without executing the file or printing values.
        value=$(awk -v key="$key" '
            index($0, key "=") == 1 { value = substr($0, length(key) + 2) }
            END { sub(/^[[:space:]]+/, "", value); sub(/[[:space:]]+$/, "", value); print value }
        ' "$env_file")
        case "$value" in
            \"*\") value=${value:1:${#value}-2} ;;
            \'*\') value=${value:1:${#value}-2} ;;
        esac
        if [[ "$value" != *[![:space:]]* || "$value" == \#* ]]; then
            fail "$key is missing or empty in $env_file"
        else
            printf 'OK    %s is set\n' "$key"
        fi
    done
    unset value
else
    fail "Cannot read $env_file (template: env.example)"
fi
runpod_config="$HOME/.runpod/config.toml"
if [[ -f "$runpod_config" ]]; then
    printf 'OK    %s exists\n' "$runpod_config"
else
    fail "Missing $runpod_config. Run: uv tool install --python 3.12 'skypilot[runpod,aws,gcp]' && uvx --from runpod runpod config (then sky check runpod)"
fi

printf '\n== SkyPilot ==\n'
if command -v sky >/dev/null 2>&1; then
    for cloud in runpod aws; do
        printf '\n$ sky check %s\n' "$cloud"
        output=$(sky check "$cloud" </dev/null 2>&1) || fail "sky check $cloud failed"
        printf '%s\n' "$output"
        # A zero exit can include disabled clouds or storage-only access.
        if ! awk -v cloud="$cloud" '
            { gsub(/\033\[[0-9;]*m/, "") }
            tolower($1) == cloud ":" && $2 == "enabled" &&
                (NF == 2 || tolower($0) ~ /\[.*compute/) { enabled = 1 }
            END { exit !enabled }
        ' <<< "$output"; then
            fail "SkyPilot did not report $cloud compute access"
        fi
    done
else
    fail 'sky is missing from PATH'
fi

printf '\n== AWS EC2 GPU quotas ==\n'
aws_region=${AWS_REGION:-${AWS_DEFAULT_REGION:-}}
if command -v aws >/dev/null 2>&1 && [[ -z "$aws_region" ]]; then
    aws_region=$(aws configure get region)
fi
aws_region=${aws_region:-us-east-1}
printf 'Region: %s (set AWS_REGION to check another region)\n' "$aws_region"

aws_codes=(L-DB2E81BA L-3819A6DF L-417A185B L-7212CCBC)
aws_labels=('G/VT On-Demand' 'G/VT Spot' 'P On-Demand' 'P Spot')
if ! command -v aws >/dev/null 2>&1; then
    fail 'aws is missing from PATH'
elif quotas=$(AWS_PAGER='' AWS_MAX_ATTEMPTS=1 aws service-quotas list-service-quotas \
        --service-code ec2 --region "$aws_region" --output text \
        --cli-connect-timeout 5 --cli-read-timeout 15 \
        --query "Quotas[?QuotaCode=='L-DB2E81BA' || QuotaCode=='L-3819A6DF' || QuotaCode=='L-417A185B' || QuotaCode=='L-7212CCBC'].[QuotaCode,Value]" \
        </dev/null); then
    for i in "${!aws_codes[@]}"; do
        code=${aws_codes[i]}
        limit=$(awk -v code="$code" '$1 == code { print $2 }' <<< "$quotas")
        if [[ -n "$limit" ]]; then
            printf '%s (%s): %s vCPU\n' "${aws_labels[i]}" "$code" "$limit"
        else
            fail "${aws_labels[i]} ($code): AWS returned no applied quota"
        fi
    done
else
    fail 'Could not read current EC2 quotas'
fi

printf '\n== GCP Compute Engine GPU quotas ==\n'
gcloud_read() {
    CLOUDSDK_CORE_DISABLE_FILE_LOGGING=1 CLOUDSDK_CORE_SHOULD_PROMPT_TO_ENABLE_API=false \
        gcloud "$@" </dev/null
}

gcp_project=
if ! command -v gcloud >/dev/null 2>&1; then
    fail 'gcloud is missing from PATH'
elif ! command -v jq >/dev/null 2>&1; then
    fail 'jq is required to read GCP and Tailscale status'
else
    gcp_project=$(gcloud_read config get-value project)
    if [[ -z "$gcp_project" || "$gcp_project" == '(unset)' ]]; then
        gcp_project=
        fail 'No active gcloud project'
    else
        printf 'Project: %s\n' "$gcp_project"
        # shellcheck disable=SC2016
        quota_rows='def quota_row($scope): [$scope, .metric, .usage, .limit] | @tsv;'
        printf 'SCOPE\tMETRIC\tUSED\tLIMIT\n'
        if ! gcloud_read compute project-info describe --project "$gcp_project" --format=json |
                jq -er "$quota_rows"'
                    .quotas[] | select(.metric == "GPUS_ALL_REGIONS") | quota_row("global")
                '; then
            fail 'Could not read the global GPU quota'
        fi
        if ! gcloud_read compute regions list --project "$gcp_project" --format=json |
                jq -er "$quota_rows"'
                    .[] | .name as $region | .quotas[]
                    | select(.metric | test("^(PREEMPTIBLE_)?NVIDIA_(RTX_PRO_6000|L40S)_GPUS$"))
                    | quota_row($region)
                '; then
            fail 'Could not read regional Compute Engine GPU quota rows'
        fi
        # G4 standard quota has a GPU-family dimension in Cloud Quotas.
        if ! gcloud_read quotas info list --service=compute.googleapis.com \
                --project "$gcp_project" --format=json |
                jq -er '
                    .[] | .quotaId as $id | .dimensionsInfos[]?
                    | select(any(.dimensions[]?; ascii_upcase == "NVIDIA_RTX_PRO_6000"))
                    | [(.dimensions.region // ((.applicableLocations // []) | join(","))),
                       $id, "n/a", .details.value] | @tsv
                '; then
            fail 'Could not read G4 on-demand GPU-family quota rows'
        fi
    fi
fi

printf '\n== Tailscale ==\n'
if ! command -v tailscale >/dev/null 2>&1; then
    fail 'tailscale is missing from PATH'
elif ! command -v jq >/dev/null 2>&1; then
    fail 'jq is required to read Tailscale status'
elif status=$(tailscale status --json </dev/null); then
    if jq -e '.BackendState == "Running" and .Self.Online == true' <<< "$status" >/dev/null; then
        printf 'OK    Tailscale is connected\n'
    else
        fail 'Tailscale is not connected'
    fi
    if jq -e '.CurrentTailnet.MagicDNSEnabled == true' <<< "$status" >/dev/null; then
        printf 'OK    MagicDNS is enabled\n'
    else
        fail 'MagicDNS is off or unavailable'
    fi
else
    fail 'Could not read Tailscale status'
fi

printf '\n== Manual steps (printed only) ==\n'
printf 'AWS: choose DESIRED_VCPUS for the matching quota and region, then use the command or console.\n'
for i in "${!aws_codes[@]}"; do
    code=${aws_codes[i]}
    printf '%s: https://%s.console.aws.amazon.com/servicequotas/home?region=%s#!/services/ec2/quotas/%s\n' \
        "${aws_labels[i]}" "$aws_region" "$aws_region" "$code"
    # shellcheck disable=SC2016
    printf '  aws service-quotas request-service-quota-increase --service-code ec2 --quota-code %s --region %q --desired-value "$DESIRED_VCPUS"\n' \
        "$code" "$aws_region"
done
gcp_console='https://console.cloud.google.com/iam-admin/quotas'
if [[ -n "$gcp_project" ]]; then
    gcp_console+="?project=$gcp_project"
fi
printf 'GCP: %s\n' "$gcp_console"
cat <<'GUIDANCE'
  Select the project and filter Service to Compute Engine API. For G4, look for
  GPU_FAMILY:NVIDIA_RTX_PRO_6000 (on-demand) or PREEMPTIBLE_NVIDIA_RTX_PRO_6000_GPUS
  (Spot) in the target region, and check GPUs (all regions).
  Select the quota, choose Edit quotas, enter the new limit, and submit the request.
  To enable GCP in SkyPilot, run sky check gcp once yourself. It can enable Google Cloud APIs.
Tailscale DNS: https://login.tailscale.com/admin/dns
  Enable MagicDNS.
Tailscale access controls: https://login.tailscale.com/admin/acls
  Run tailscale ip -4 on the Mac. Substitute that IP for the example host in
  tailscale/acl-snippet.hujson and merge its entries into the tailnet policy.
  Review existing ACLs and grants for broader access to tag:portable-cluster.
Tailscale auth keys: https://login.tailscale.com/admin/settings/keys
  Choose Generate auth key. Enable Reusable and Ephemeral, and select the
  tag:portable-cluster tag. If the tailnet requires device approval, enable
  Pre-approved. Generate the key and store it as TS_AUTHKEY in
  ~/.config/portable-cluster/env.
GUIDANCE

exit "$failed"
