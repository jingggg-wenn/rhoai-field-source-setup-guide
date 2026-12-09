#!/usr/bin/env bash
# Prepare the AI Safety notebooks and kernel in each participant's Field Source Workbench.
# Run as a cluster administrator after preparing the Field Source platform.
# Set WORKSHOP_USERS to a comma-separated list to override Keycloak discovery.
set -euo pipefail

fail() { printf '%s\n' "$*" >&2; exit 1; }

[[ $# -le 1 ]] || fail "Usage: bash setup_ai_safety_by_users.sh [workshop-branch-or-tag]"
revision=${1:-main}
[[ "$revision" =~ ^[a-zA-Z0-9][a-zA-Z0-9./_-]*$ ]] || fail "Use a valid workshop branch or tag."
script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
workbench=my-workbench
repository=https://github.com/hyogrin/rhoai-ai-safety-workshop.git

oc whoami --request-timeout=15s >/dev/null || fail "Log in to the Field Source cluster as an administrator."
runner=$(curl -fsSL --retry 2 "https://raw.githubusercontent.com/hyogrin/rhoai-ai-safety-workshop/$revision/scripts/workbench-checkout.sh") ||
  fail "Publish the workshop release with scripts/workbench-checkout.sh first."
[[ -n "$runner" ]] || fail "The Workbench checkout script is empty."

users=()
if [[ -n "${WORKSHOP_USERS:-}" ]]; then
  IFS=',' read -ra users <<< "$WORKSHOP_USERS"
else
  discovered=$(oc -n "${KC_NAMESPACE:-keycloak}" get keycloakrealmimport "${KC_REALM_IMPORT_NAME:-sso}" \
    -o 'jsonpath={range .spec.realm.users[*]}{.username}{"\n"}{end}' --request-timeout=15s) ||
    fail "Set WORKSHOP_USERS or check the Keycloak workshop user list."
  skipped_users=${SKIP_ADMIN:-admin}
  while IFS= read -r username; do
    [[ -z "$username" || ",$skipped_users," == *",$username,"* ]] && continue
    users+=("$username")
  done <<< "$discovered"
fi
[[ ${#users[@]} -gt 0 ]] || fail "No workshop users found."

missing=()
for username in "${users[@]}"; do
  [[ "$username" =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]] || fail "Invalid workshop username: $username"
  notebook=$(oc -n "$username" get notebook "$workbench" --ignore-not-found \
    -o 'jsonpath={.metadata.name}' --request-timeout=15s) || fail "Could not look up $username/$workbench."
  [[ -n "$notebook" ]] || missing+=("$username")
done
if [[ ${#missing[@]} -gt 0 ]]; then
  missing_users=$(IFS=,; printf '%s' "${missing[*]}")
  WORKBENCH_NAME="$workbench" WORKSHOP_USERS="$missing_users" bash "$script_dir/setup_workbench_by_users.sh"
fi

prepare_workbench() {
  local project=$1 container
  container=$(oc -n "$project" get notebook "$workbench" --request-timeout=15s \
    -o 'jsonpath={.spec.template.spec.containers[0].name}') || return 1
  [[ -n "$container" ]] || return 1
  oc -n "$project" wait --for=create "statefulset/$workbench" --timeout=120s &&
    oc -n "$project" rollout status "statefulset/$workbench" --timeout=300s &&
    oc -n "$project" exec "statefulset/$workbench" -c "$container" -- \
      bash -c "$runner" bash "$repository" "$revision" --prepare-environment
}

failed=()
for username in "${users[@]}"; do
  printf 'Preparing %s/%s (%s)\n' "$username" "$workbench" "$revision"
  if ! prepare_workbench "$username"; then
    failed+=("$username")
  fi
done
[[ ${#failed[@]} -eq 0 ]] || fail "AI Safety Workbench preparation failed for: ${failed[*]}. Fix the errors above and rerun."
printf 'AI Safety notebooks and kernels are ready. Continue with deploy-showroom.sh.\n'
