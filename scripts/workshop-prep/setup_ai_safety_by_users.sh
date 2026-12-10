#!/usr/bin/env bash
# Prepare the AI Safety Python dependencies and kernel in existing Field Source Workbenches.
# Run as a cluster administrator after the standard Workbenches are ready.
# Set WORKSHOP_USERS to a comma-separated list to override Keycloak discovery.
set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; BOLD='\033[1m'; NC='\033[0m'
info()    { echo -e "${CYAN}[INFO]${NC} $*"; }
success() { echo -e "${GREEN}[OK]${NC}   $*"; }
warn()    { echo -e "${YELLOW}[WARN]${NC} $*"; }
error()   { echo -e "${RED}[ERR]${NC}  $*" >&2; }
fail()    { error "$*"; exit 1; }

duration() { local s=$1; printf '%dm%02ds' $((s / 60)) $((s % 60)); }
# Indent command output so it sits visibly under the current user's header.
indent() { while IFS= read -r line; do printf '       %s\n' "$line"; done; }
user_header() {
  local label="----- $1 ($2/$3) "
  local pad=$(( 60 - ${#label} )); (( pad > 0 )) || pad=0
  echo ""
  echo -e "${BOLD}${label}$(printf '%*s' "$pad" '' | tr ' ' '-')${NC}"
}

[[ $# -le 1 ]] || fail "Usage: bash setup_ai_safety_by_users.sh [workshop-branch-or-tag]"
revision=${1:-main}
[[ "$revision" =~ ^[a-zA-Z0-9][a-zA-Z0-9./_-]*$ ]] || fail "Use a valid workshop branch or tag."
workbench=my-workbench
release_source="https://raw.githubusercontent.com/hyogrin/rhoai-ai-safety-workshop/$revision"
script_start=$(date +%s)

info "AI Safety Workbench setup (workshop ref: ${revision})"
echo ""

###############################################################################
# Prerequisites
###############################################################################
oc whoami --request-timeout=15s >/dev/null 2>&1 || fail "Log in to the Field Source cluster as an administrator."
success "Logged in: $(oc whoami) @ $(oc whoami --show-server)"

runner=$(curl -fsSL --retry 2 "$release_source/scripts/setup-workbench.sh") ||
  fail "Could not download scripts/setup-workbench.sh at ref '${revision}'. Publish the workshop release first."
[[ -n "$runner" ]] || fail "The Workbench setup script is empty."
success "Downloaded Workbench setup script (ref ${revision})"

###############################################################################
# Workshop users
###############################################################################
users=()
if [[ -n "${WORKSHOP_USERS:-}" ]]; then
  IFS=',' read -ra users <<< "$WORKSHOP_USERS"
  user_source="WORKSHOP_USERS"
else
  discovered=$(oc -n "${KC_NAMESPACE:-keycloak}" get keycloakrealmimport "${KC_REALM_IMPORT_NAME:-sso}" \
    -o 'jsonpath={range .spec.realm.users[*]}{.username}{"\n"}{end}' --request-timeout=15s) ||
    fail "Set WORKSHOP_USERS or check the Keycloak workshop user list."
  skipped_users=${SKIP_ADMIN:-admin}
  while IFS= read -r username; do
    [[ -z "$username" || ",$skipped_users," == *",$username,"* ]] && continue
    users+=("$username")
  done <<< "$discovered"
  user_source="Keycloak"
fi
[[ ${#users[@]} -gt 0 ]] || fail "No workshop users found."

for username in "${users[@]}"; do
  [[ "$username" =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]] || fail "Invalid workshop username: $username"
done
success "${#users[@]} user(s) from ${user_source}: ${users[*]}"

###############################################################################
# Per-user preparation
###############################################################################
prepare_workbench() {
  local project=$1 container
  container=$(oc -n "$project" get notebook "$workbench" --ignore-not-found --request-timeout=15s \
    -o 'jsonpath={.spec.template.spec.containers[0].name}') || {
    error "${project}: could not read Notebook ${workbench}"; return 1; }
  if [[ -z "$container" ]]; then
    error "${project}: no Workbench found at ${project}/${workbench}. Run setup_workbench_by_users.sh first."
    return 1
  fi

  info "Waiting for ${workbench} to be ready (up to 300s)..."
  if ! oc -n "$project" rollout status "statefulset/$workbench" --timeout=300s 2>&1 | indent; then
    error "${project}: ${workbench} did not become ready within 300s"
    return 1
  fi

  info "Installing AI Safety packages and kernel..."
  if ! oc -n "$project" exec "statefulset/$workbench" -c "$container" -- \
      bash -c "$runner" bash --prepare-environment /opt/app-root/src "$release_source" 2>&1 | indent; then
    error "${project}: AI Safety setup failed inside ${workbench} (see output above)"
    return 1
  fi
}

ready=()
failed=()
total=${#users[@]}
index=0
for username in "${users[@]}"; do
  index=$((index + 1))
  user_header "$username" "$index" "$total"
  user_start=$(date +%s)
  if prepare_workbench "$username"; then
    ready+=("$username")
    success "${username}: ready ($(duration $(( $(date +%s) - user_start ))))"
  else
    failed+=("$username")
    warn "${username}: skipped after error ($(duration $(( $(date +%s) - user_start ))))"
  fi
done

###############################################################################
# Summary
###############################################################################
echo ""
echo "=============================================="
if [[ ${#failed[@]} -eq 0 ]]; then
  success "AI Safety packages and kernels are ready."
else
  warn "AI Safety setup finished with failures."
fi
echo ""
echo "  Workshop ref : ${revision}"
echo "  Workbench    : ${workbench}"
echo "  Kernel       : Python 3.12 (compulsory pizza)"
echo "  Ready        : ${#ready[@]}/${total}${ready[*]:+ (${ready[*]})}"
[[ ${#failed[@]} -eq 0 ]] || echo -e "  ${RED}Failed       : ${#failed[@]}/${total} (${failed[*]})${NC}"
echo "  Total time   : $(duration $(( $(date +%s) - script_start )))"
echo ""
if [[ ${#failed[@]} -eq 0 ]]; then
  echo "  Next: run deploy-showroom.sh (step 8)"
else
  echo "  Next: fix the errors above, then re-run for the failed users:"
  echo "        WORKSHOP_USERS=\"$(IFS=,; echo "${failed[*]}")\" bash setup_ai_safety_by_users.sh ${revision}"
fi
echo "=============================================="

[[ ${#failed[@]} -eq 0 ]] || exit 1
