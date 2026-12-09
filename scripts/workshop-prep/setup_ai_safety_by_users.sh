#!/usr/bin/env bash
# Prepare the AI Safety Python dependencies and kernel in existing Field Source Workbenches.
# Run as a cluster administrator after the standard Workbenches are ready.
# Set WORKSHOP_USERS to a comma-separated list to override Keycloak discovery.
set -euo pipefail

fail() { printf '%s\n' "$*" >&2; exit 1; }

[[ $# -le 1 ]] || fail "Usage: bash setup_ai_safety_by_users.sh [workshop-branch-or-tag]"
revision=${1:-main}
[[ "$revision" =~ ^[a-zA-Z0-9][a-zA-Z0-9./_-]*$ ]] || fail "Use a valid workshop branch or tag."
workbench=my-workbench
release_source="https://raw.githubusercontent.com/hyogrin/rhoai-ai-safety-workshop/$revision"

oc whoami --request-timeout=15s >/dev/null || fail "Log in to the Field Source cluster as an administrator."
runner=$(curl -fsSL --retry 2 "$release_source/scripts/setup-workbench.sh") ||
  fail "Publish the workshop release with the Workbench setup script first."
[[ -n "$runner" ]] || fail "The Workbench setup script is empty."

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

for username in "${users[@]}"; do
  [[ "$username" =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]] || fail "Invalid workshop username: $username"
done

prepare_workbench() {
  local project=$1 container
  container=$(oc -n "$project" get notebook "$workbench" --ignore-not-found --request-timeout=15s \
    -o 'jsonpath={.spec.template.spec.containers[0].name}') || return 1
  if [[ -z "$container" ]]; then
    printf 'Expected an existing Field Source Workbench with a notebook container at %s/%s.\n' "$project" "$workbench" >&2
    return 1
  fi
  oc -n "$project" rollout status "statefulset/$workbench" --timeout=300s &&
    oc -n "$project" exec "statefulset/$workbench" -c "$container" -- \
      bash -c "$runner" bash --prepare-environment /opt/app-root/src "$release_source"
}

failed=()
for username in "${users[@]}"; do
  printf 'Preparing %s/%s (%s)\n' "$username" "$workbench" "$revision"
  if ! prepare_workbench "$username"; then
    failed+=("$username")
  fi
done
[[ ${#failed[@]} -eq 0 ]] || fail "AI Safety Workbench preparation failed for: ${failed[*]}. Fix the errors above and rerun."
printf 'AI Safety packages and kernels are ready. Continue with deploy-showroom.sh.\n'
