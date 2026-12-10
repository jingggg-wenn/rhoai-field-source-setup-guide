#!/bin/bash
###############################################################################
# deploy-oc-mcp-server.sh
#
# Deploy ONE shared, cluster-wide, read-only OpenShift MCP server and
# register it in Gen AI Studio, so every user on the cluster can select it in
# the AI Playground and ask the model questions about live cluster state
# (pods, events, logs, resources) in any namespace.
#
# It uses the same container image as the AI hub MCP catalog entry
# "openshift-mcp-server", deployed through the MCP Lifecycle Operator
# (MCPServer custom resource), exactly like the catalog "Deploy" button.
#
# Target: RHOAI 3.5.2 on OpenShift 4.22+ (CPU only, no GPU required)
#
# --------------------------------------------------------------------------
# What gets created
# --------------------------------------------------------------------------
#
#   Namespace          : mcp-shared
#   ServiceAccount     : mcp-cluster-viewer           (in mcp-shared)
#   ClusterRoleBinding : mcp-cluster-viewer-mcp-shared -> ClusterRole "view"
#   ConfigMap          : openshift-mcp-server-config   (server settings)
#   MCPServer          : openshift-mcp-readonly
#                        image registry.redhat.io/openshift-mcp-tech-preview/
#                              openshift-mcp-server-rhel9:0.4
#                        requests 100m / 128Mi, limits 1 CPU / 512Mi
#   Gen AI Studio entry: key "OpenShift-MCP-Cluster-Read-Only" in ConfigMap
#                        gen-ai-aa-mcp-servers (redhat-ods-applications)
#                        url http://openshift-mcp-readonly.mcp-shared.svc
#                            .cluster.local:8080/mcp
#
#   If needed, the DSC component mcplifecycleoperator is set to Managed
#   (RHOAI 3.5 defaults it to Removed).
#
# --------------------------------------------------------------------------
# What users can do with it
# --------------------------------------------------------------------------
#
#   - Read pods, logs, events, deployments and other resources in EVERY
#     namespace (built-in ClusterRole "view").
#   - Nothing else: no Secrets (blocked by "view" AND by the server itself),
#     no nodes/cluster-scoped admin objects, and no write tools
#     (read_only = true hides every create/update/delete tool).
#   - The model must support tool calling. For Gemma 4, deploy it with
#     --enable-auto-tool-choice --tool-call-parser=gemma4.
#
#   WARNING: the endpoint has NO authentication inside the cluster. Anyone
#   who can reach the Service, or select the entry in the Playground, gets
#   the read access above. Use it on workshop/demo clusters only.
#
# --------------------------------------------------------------------------
# Key design decisions
# --------------------------------------------------------------------------
#
# 1. Standalone and idempotent.
#    Every object is applied declaratively (oc apply) and every check reads
#    current state first. Re-running converges to the same end state and
#    does not restart a healthy MCP server unless its settings changed.
#
# 2. Server always acts as its own ServiceAccount.
#    cluster_auth_mode = "kubeconfig" in config.toml. The server's default
#    ("passthrough") would use a caller's bearer token when one is sent;
#    on clusters where users are cluster-admin that would bypass the
#    "view" scoping. Verified: a request carrying an admin token is still
#    evaluated as system:serviceaccount:mcp-shared:mcp-cluster-viewer.
#
# 3. Gen AI Studio registration is a targeted merge patch.
#    gen-ai-aa-mcp-servers is a single, cluster-wide ConfigMap shared by
#    every registered MCP server. Only this script's key is added/updated
#    (oc patch --type=merge); other entries are never touched. The JSON
#    value is built with python3, so quoting is always valid. If the
#    ConfigMap does not exist yet, it is created.
#
# 4. DSC change is a targeted merge patch.
#    Only spec.components.mcplifecycleoperator.managementState is patched,
#    and only if it is not already Managed.
#
# 5. No clashes with existing content.
#    Everything this script creates is labelled
#    app.kubernetes.io/managed-by=deploy-oc-mcp-server. Before
#    changing anything, Step 1 checks every target name: if an object with
#    the same name exists but was NOT created by this script, or the Gen AI
#    Studio key already points at a different URL, the script aborts and
#    changes nothing. Override the names (see Usage) to run next to it.
#
# 6. Clean removal.
#    --delete removes only objects carrying the managed-by label, and the
#    Gen AI Studio key only if it still points at this server.
#
# 7. Renames are migrated, not duplicated.
#    If the Gen AI Studio key points at an MCPServer that this script
#    created earlier in the same namespace under another name (for example
#    openshift-mcp-server before it was renamed to openshift-mcp-readonly),
#    that is not a clash: the new MCPServer is created, the key is switched
#    to it, and the old MCPServer is deleted. Any other MCPServer in the
#    namespace carrying the managed-by label is removed the same way.
#
# --------------------------------------------------------------------------
# Execution order
# --------------------------------------------------------------------------
#
#   Step  | What                                          | Risk
#   ------|-----------------------------------------------|------------------
#    1    | Prerequisites + name-clash check              | None
#    2    | MCP Lifecycle Operator (patch DSC if needed)  | None
#    3    | Namespace, ServiceAccount, cluster view RBAC  | None
#    4    | Server configuration ConfigMap                | None
#    5    | MCPServer + wait for Ready                    | None
#    6    | Register in Gen AI Studio                     | None
#    7    | Verification                                  | None
#
# All steps are idempotent. Safe to re-run at any time.
#
# --------------------------------------------------------------------------
# Usage
# --------------------------------------------------------------------------
#
#   bash deploy-oc-mcp-server.sh            # deploy / update
#   bash deploy-oc-mcp-server.sh --delete   # remove it again
#
#   # Straight from GitHub:
#   curl -sL <raw-url> | bash
#   curl -sL <raw-url> | bash -s -- --delete
#
#   # Override names if needed:
#   MCP_NAMESPACE=my-mcp MCP_DISPLAY_KEY=My-OpenShift-MCP bash deploy-oc-mcp-server.sh
#
#   Overridable variables (defaults):
#     MCP_NAMESPACE   mcp-shared
#     MCP_NAME        openshift-mcp-readonly
#     MCP_DISPLAY_KEY OpenShift-MCP-Cluster-Read-Only   (name in Gen AI Studio)
#
# --------------------------------------------------------------------------
# Prerequisites
# --------------------------------------------------------------------------
#
#   - oc login completed with cluster-admin
#   - RHOAI 3.5.2 Operator installed, DataScienceCluster 'default-dsc' exists
#   - Gen AI Studio enabled (OdhDashboardConfig genAiStudio: true; set by
#     field-source-enable-all-features-35.sh)
#   - python3 available (it is in the OpenShift Web Terminal)
#
# Created: 04 Dec 2026
# Last modified: 04 Dec 2026
###############################################################################
set -euo pipefail

SCRIPT_START=$(date +%s)

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; BOLD='\033[1m'; NC='\033[0m'
elapsed() { local now; now=$(date +%s); local e=$((now - SCRIPT_START)); printf '%dm%02ds' $((e/60)) $((e%60)); }
info()    { echo -e "${CYAN}[INFO]${NC} ($(elapsed)) $*"; }
success() { echo -e "${GREEN}[OK]${NC}   $*"; }
warn()    { echo -e "${YELLOW}[WARN]${NC} $*"; }
error()   { echo -e "${RED}[ERR]${NC}  $*"; }

###############################################################################
# Configuration (override with environment variables)
###############################################################################
MCP_NAMESPACE="${MCP_NAMESPACE:-mcp-shared}"
MCP_NAME="${MCP_NAME:-openshift-mcp-readonly}"
MCP_DISPLAY_KEY="${MCP_DISPLAY_KEY:-OpenShift-MCP-Cluster-Read-Only}"

MCP_SA="mcp-cluster-viewer"
MCP_CRB="mcp-cluster-viewer-${MCP_NAMESPACE}"
MCP_CONFIG_CM="openshift-mcp-server-config"
MCP_IMAGE="registry.redhat.io/openshift-mcp-tech-preview/openshift-mcp-server-rhel9:0.4"
MCP_PORT=8080
MCP_PATH="/mcp"
MCP_URL="http://${MCP_NAME}.${MCP_NAMESPACE}.svc.cluster.local:${MCP_PORT}${MCP_PATH}"
MCP_DESCRIPTION="Shared read-only OpenShift MCP server. Lists and reads pods, events, logs and resources in every namespace (view role, never Secrets). No write tools."

ODH_NS="redhat-ods-applications"
GENAI_CM="gen-ai-aa-mcp-servers"
DSC_NAME="default-dsc"

# Ownership marker: every object this script creates carries it. Existing
# objects with the same name but WITHOUT the marker are treated as someone
# else's and are never modified (the script aborts instead).
MANAGED_BY_KEY="app.kubernetes.io/managed-by"
MANAGED_BY="deploy-oc-mcp-server"

RAW_URL="https://raw.githubusercontent.com/jingggg-wenn/rhoai-field-source-setup-guide/main/scripts/add-on-scripts/deploy-oc-mcp-server.sh"

MODE="deploy"
[[ "${1:-}" == "--delete" ]] && MODE="delete"

echo "=============================================="
echo " RHOAI 3.5.2 Field Source -- Cluster-wide OpenShift MCP server"
echo "=============================================="
echo ""
if [ "$MODE" = "deploy" ]; then
    echo -e "${BOLD}  Step  | What                                         | Risk${NC}"
    echo -e "${BOLD}  ------|----------------------------------------------|-----------------${NC}"
    echo "   1    | Prerequisites + name-clash check             | None"
    echo "   2    | MCP Lifecycle Operator (patch DSC if needed) | None"
    echo "   3    | Namespace, ServiceAccount, cluster view RBAC | None"
    echo "   4    | Server configuration ConfigMap               | None"
    echo "   5    | MCPServer + wait for Ready                   | None"
    echo "   6    | Register in Gen AI Studio                    | None"
    echo "   7    | Verification                                 | None"
    echo ""
fi
info "Mode: ${MODE} | Namespace: ${MCP_NAMESPACE} | MCPServer: ${MCP_NAME} | Gen AI Studio key: ${MCP_DISPLAY_KEY}"
echo ""

###############################################################################
# Helper: wait_for -- run a check command in a loop with a progress bar
#
# Usage:
#   wait_for <timeout_sec> <label> <check_command>
#
# The check_command is eval'd each iteration. Returns 0 when the check
# passes, or 1 if the timeout is reached.
###############################################################################
wait_for() {
    local timeout="$1"
    local label="$2"
    shift 2
    local check_cmd="$*"

    local elapsed=0
    local interval=5
    local spin_chars='|/-\'
    local spin_idx=0
    local bar_width=30

    while [ $elapsed -lt "$timeout" ]; do
        if bash -c "$check_cmd" &>/dev/null; then
            printf '\r%-70s\r' " "
            success "$label"
            return 0
        fi

        local pct=$(( elapsed * 100 / timeout ))
        local filled=$(( pct * bar_width / 100 ))
        local empty=$(( bar_width - filled ))
        local spin_char="${spin_chars:$spin_idx:1}"
        spin_idx=$(( (spin_idx + 1) % 4 ))

        local bar=""
        for (( _b=0; _b<filled; _b++ )); do bar+="="; done
        if [ $filled -lt $bar_width ]; then bar+=">"; fi
        for (( _b=0; _b<empty-1; _b++ )); do bar+=" "; done

        printf '\r  %s [%-*s] %3d%% (%ds/%ds) %s' \
            "$spin_char" "$bar_width" "$bar" "$pct" "$elapsed" "$timeout" "$label"

        sleep "$interval"
        elapsed=$((elapsed + interval))
    done

    printf '\r%-70s\r' " "
    warn "$label -- timeout after ${timeout}s"
    return 1
}

###############################################################################
# Helper: owner_state <kind> <name> [namespace]
#
# Prints one of:
#   free    -- object does not exist
#   ours    -- object carries our managed-by label
#   foreign -- exists and belongs to someone else (do not touch)
###############################################################################
owner_state() {
    local kind="$1" name="$2" ns="${3:-}" labels
    local nsarg=()
    [ -n "$ns" ] && nsarg=(-n "$ns")
    labels=$(oc get "$kind" "$name" ${nsarg[@]+"${nsarg[@]}"} \
        -o go-template='{{range $k,$v := .metadata.labels}}{{$k}}={{$v}}{{"\n"}}{{end}}' 2>/dev/null) \
        || { echo free; return; }
    if grep -qx "${MANAGED_BY_KEY}=${MANAGED_BY}" <<<"$labels"; then
        echo ours
    else
        echo foreign
    fi
}

###############################################################################
# Helper: genai_key_url -- URL currently registered under MCP_DISPLAY_KEY
# (empty if the ConfigMap or the key does not exist)
###############################################################################
genai_key_url() {
    # `|| true`: the ConfigMap does not exist until the first MCP server is
    # registered. Without it, pipefail + set -e exits the script silently.
    { oc get configmap "$GENAI_CM" -n "$ODH_NS" -o json 2>/dev/null || true; } | KEY="$MCP_DISPLAY_KEY" python3 -c '
import json, os, sys
try:
    data = json.load(sys.stdin).get("data", {})
    print(json.loads(data[os.environ["KEY"]]).get("url", ""))
except Exception:
    print("")'
}

###############################################################################
# Helper: prev_owned_name <url>
#
# If <url> points at http://<name>.<MCP_NAMESPACE>.svc... and MCPServer
# <name> in MCP_NAMESPACE was created by this script (managed-by label),
# print <name> -- this is an earlier name of the same server.
# Otherwise print nothing.
###############################################################################
prev_owned_name() {
    local url="$1" host name rest ns
    [ -n "$url" ] || return 0
    host="${url#*://}"; host="${host%%[:/]*}"
    name="${host%%.*}"; rest="${host#*.}"; ns="${rest%%.*}"
    [ "$ns" = "$MCP_NAMESPACE" ] || return 0
    [ "$name" != "$MCP_NAME" ] || return 0
    oc get crd mcpservers.mcp.x-k8s.io &>/dev/null || return 0
    if [ "$(owner_state mcpserver "$name" "$MCP_NAMESPACE")" = "ours" ]; then
        echo "$name"
    fi
}

###############################################################################
# Step 1: Prerequisites + name-clash check (abort if anything is wrong)
###############################################################################
[ "$MODE" = "deploy" ] && info "=== Step 1/7: Prerequisites + name-clash check ==="

if ! oc whoami &>/dev/null; then
    error "oc login required"
    exit 1
fi
if ! oc auth can-i '*' '*' --all-namespaces &>/dev/null; then
    error "User '$(oc whoami)' is not cluster-admin. Log in as a cluster-admin."
    exit 1
fi
success "Logged in as $(oc whoami) on $(oc whoami --show-server)"

if ! command -v python3 &>/dev/null; then
    error "python3 is required (builds the Gen AI Studio JSON entry)"
    exit 1
fi

###############################################################################
# --delete: remove only what this script created
###############################################################################
if [ "$MODE" = "delete" ]; then
    info "=== Removing cluster-wide OpenShift MCP server ==="
    if [ "$(genai_key_url)" = "$MCP_URL" ] || [ -n "$(prev_owned_name "$(genai_key_url)")" ]; then
        oc patch configmap "$GENAI_CM" -n "$ODH_NS" --type=json \
            -p "[{\"op\":\"remove\",\"path\":\"/data/${MCP_DISPLAY_KEY}\"}]" >/dev/null
        success "Removed key '${MCP_DISPLAY_KEY}' from ${GENAI_CM} (other entries kept)"
    else
        info "Key '${MCP_DISPLAY_KEY}' not registered for ${MCP_URL} -- left as is"
    fi
    if [ "$(owner_state clusterrolebinding "$MCP_CRB")" = "ours" ]; then
        oc delete clusterrolebinding "$MCP_CRB" >/dev/null
        success "Deleted ClusterRoleBinding ${MCP_CRB}"
    else
        info "ClusterRoleBinding ${MCP_CRB} not created by this script -- left as is"
    fi
    case "$(owner_state namespace "$MCP_NAMESPACE")" in
        ours)
            oc delete namespace "$MCP_NAMESPACE" --wait=false >/dev/null
            success "Deleting namespace ${MCP_NAMESPACE} (MCPServer, ServiceAccount, ConfigMap go with it)" ;;
        foreign)
            for m in $(oc get mcpserver -n "$MCP_NAMESPACE" -l "${MANAGED_BY_KEY}=${MANAGED_BY}" -o name 2>/dev/null); do
                oc delete "$m" -n "$MCP_NAMESPACE" >/dev/null
                success "Deleted ${m} (namespace ${MCP_NAMESPACE} not ours -- kept)"
            done
            for obj in "configmap/${MCP_CONFIG_CM}" "serviceaccount/${MCP_SA}"; do
                if [ "$(owner_state "${obj%%/*}" "${obj#*/}" "$MCP_NAMESPACE")" = "ours" ]; then
                    oc delete "$obj" -n "$MCP_NAMESPACE" >/dev/null
                    success "Deleted ${obj}"
                fi
            done ;;
        free)
            info "Namespace ${MCP_NAMESPACE} does not exist -- nothing to delete" ;;
    esac
    echo ""
    success "Done. Total time: $(elapsed)"
    exit 0
fi

# Name-clash check: abort before changing anything.
CLASHES=()
[ "$(owner_state namespace "$MCP_NAMESPACE")" = "foreign" ] && \
    info "Namespace ${MCP_NAMESPACE} already exists (not created by this script) -- will only add objects to it"
[ "$(owner_state clusterrolebinding "$MCP_CRB")" = "foreign" ] && CLASHES+=("ClusterRoleBinding ${MCP_CRB}")
for obj in "serviceaccount/${MCP_SA}" "configmap/${MCP_CONFIG_CM}" "mcpserver/${MCP_NAME}"; do
    if oc get crd mcpservers.mcp.x-k8s.io &>/dev/null || [ "${obj%%/*}" != "mcpserver" ]; then
        [ "$(owner_state "${obj%%/*}" "${obj#*/}" "$MCP_NAMESPACE")" = "foreign" ] && \
            CLASHES+=("${obj} in ${MCP_NAMESPACE}")
    fi
done
CURRENT_URL=$(genai_key_url)
if [ -n "$CURRENT_URL" ] && [ "$CURRENT_URL" != "$MCP_URL" ]; then
    PREV_NAME=$(prev_owned_name "$CURRENT_URL")
    if [ -n "$PREV_NAME" ]; then
        info "Gen AI Studio key '${MCP_DISPLAY_KEY}' points at earlier server '${PREV_NAME}' (created by this script) -- will rename it to '${MCP_NAME}'"
    else
        CLASHES+=("Gen AI Studio key '${MCP_DISPLAY_KEY}' already points at ${CURRENT_URL}")
    fi
fi
if [ ${#CLASHES[@]} -gt 0 ]; then
    error "Name clash -- these already exist and were not created by this script:"
    for c in "${CLASHES[@]}"; do echo -e "  ${RED}[!!]${NC} ${c}"; done
    echo "  Nothing was changed. Re-run with different names, for example:"
    echo "    MCP_NAMESPACE=mcp-shared-2 MCP_DISPLAY_KEY=OpenShift-MCP-2 bash $(basename "${BASH_SOURCE[0]:-deploy-oc-mcp-server.sh}")"
    exit 1
fi
success "No name clashes"

if ! oc get datasciencecluster "$DSC_NAME" &>/dev/null; then
    error "DataScienceCluster '${DSC_NAME}' not found. Install RHOAI first."
    exit 1
fi
success "DataScienceCluster ${DSC_NAME} found"
echo ""

###############################################################################
# Step 2: MCP Lifecycle Operator
###############################################################################
info "=== Step 2/7: MCP Lifecycle Operator ==="
MCP_STATE=$(oc get datasciencecluster "$DSC_NAME" \
    -o jsonpath='{.spec.components.mcplifecycleoperator.managementState}' 2>/dev/null || true)
if [ "$MCP_STATE" = "Managed" ]; then
    success "mcplifecycleoperator already Managed"
else
    warn "mcplifecycleoperator is '${MCP_STATE:-unset (defaults to Removed)}' -- setting it to Managed"
    oc patch datasciencecluster "$DSC_NAME" --type=merge \
        -p '{"spec":{"components":{"mcplifecycleoperator":{"managementState":"Managed"}}}}' >/dev/null
    success "DSC patched: mcplifecycleoperator=Managed"
fi
wait_for 300 "MCPServer CRD (mcpservers.mcp.x-k8s.io)" \
    'oc get crd mcpservers.mcp.x-k8s.io' || { error "MCPServer CRD did not appear"; exit 1; }
wait_for 300 "MCPLifecycleOperatorReady=True" \
    "oc get datasciencecluster ${DSC_NAME} -o jsonpath='{.status.conditions[?(@.type==\"MCPLifecycleOperatorReady\")].status}' | grep -q True" \
    || { error "MCP Lifecycle Operator is not Ready"; exit 1; }
echo ""

###############################################################################
# Step 3: Namespace, ServiceAccount, ClusterRoleBinding
###############################################################################
info "=== Step 3/7: Namespace, ServiceAccount, cluster-wide view RBAC ==="
if [ "$(owner_state namespace "$MCP_NAMESPACE")" = "foreign" ]; then
    success "Namespace ${MCP_NAMESPACE} exists (not ours) -- left unchanged"
else
    oc apply -f - >/dev/null <<EOF
apiVersion: v1
kind: Namespace
metadata:
  name: ${MCP_NAMESPACE}
  labels:
    ${MANAGED_BY_KEY}: ${MANAGED_BY}
  annotations:
    openshift.io/display-name: "Shared MCP servers"
    openshift.io/description: "Cluster-wide read-only MCP servers (created by ${MANAGED_BY}.sh)"
EOF
    success "Namespace ${MCP_NAMESPACE}"
fi
oc apply -f - >/dev/null <<EOF
apiVersion: v1
kind: ServiceAccount
metadata:
  name: ${MCP_SA}
  namespace: ${MCP_NAMESPACE}
  labels:
    ${MANAGED_BY_KEY}: ${MANAGED_BY}
---
# ClusterRoleBinding: read-only "view" access in EVERY namespace (never Secrets).
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRoleBinding
metadata:
  name: ${MCP_CRB}
  labels:
    ${MANAGED_BY_KEY}: ${MANAGED_BY}
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: ClusterRole
  name: view
subjects:
  - kind: ServiceAccount
    name: ${MCP_SA}
    namespace: ${MCP_NAMESPACE}
EOF
success "ServiceAccount ${MCP_SA}, ClusterRoleBinding ${MCP_CRB} -> ClusterRole view"
echo ""

###############################################################################
# Step 4: Server configuration
###############################################################################
info "=== Step 4/7: Server configuration ConfigMap ==="
oc apply -f - >/dev/null <<EOF
apiVersion: v1
kind: ConfigMap
metadata:
  name: ${MCP_CONFIG_CM}
  namespace: ${MCP_NAMESPACE}
  labels:
    ${MANAGED_BY_KEY}: ${MANAGED_BY}
data:
  # read_only         : only tools annotated read-only are exposed
  # toolsets          : core (pods, events, resources, nodes) + config
  # cluster_auth_mode : "kubeconfig" = always act as the pod's ServiceAccount,
  #                     never as a caller-supplied bearer token
  config.toml: |
    log_level = 5
    port = "${MCP_PORT}"
    read_only = true
    toolsets = ["core", "config"]
    cluster_auth_mode = "kubeconfig"
EOF
success "ConfigMap ${MCP_CONFIG_CM} (read_only=true, toolsets=core,config, cluster_auth_mode=kubeconfig)"
echo ""

###############################################################################
# Step 5: MCPServer + wait for Ready
###############################################################################
info "=== Step 5/7: MCPServer ${MCP_NAME} ==="
oc apply -f - >/dev/null <<EOF
apiVersion: mcp.x-k8s.io/v1alpha1
kind: MCPServer
metadata:
  name: ${MCP_NAME}
  namespace: ${MCP_NAMESPACE}
  labels:
    ${MANAGED_BY_KEY}: ${MANAGED_BY}
  annotations:
    mcp.opendatahub.io/catalog-server: openshift-mcp-server
    mcp.opendatahub.io/display-name: ${MCP_DISPLAY_KEY}
spec:
  source:
    type: ContainerImage
    containerImage:
      ref: ${MCP_IMAGE}
  config:
    port: ${MCP_PORT}
    path: ${MCP_PATH}
    arguments:
      - --config
      - /etc/mcp-config/config.toml
    storage:
      - path: /etc/mcp-config
        permissions: ReadOnly
        source:
          type: ConfigMap
          configMap:
            name: ${MCP_CONFIG_CM}
  runtime:
    security:
      serviceAccountName: ${MCP_SA}
    resources:
      requests:
        cpu: 100m
        memory: 128Mi
      limits:
        cpu: "1"
        memory: 512Mi
EOF
success "MCPServer ${MCP_NAME} applied"
if ! wait_for 300 "MCPServer ${MCP_NAME} Ready=True" \
    "oc get mcpserver ${MCP_NAME} -n ${MCP_NAMESPACE} -o jsonpath='{.status.conditions[?(@.type==\"Ready\")].status}' | grep -q True"; then
    error "MCPServer is not Ready. Conditions:"
    oc get mcpserver "$MCP_NAME" -n "$MCP_NAMESPACE" \
        -o jsonpath='{range .status.conditions[*]}  {.type}={.status}: {.message}{"\n"}{end}' || true
    exit 1
fi
echo ""

###############################################################################
# Step 6: Register in Gen AI Studio (gen-ai-aa-mcp-servers)
###############################################################################
info "=== Step 6/7: Register in Gen AI Studio (${ODH_NS}/${GENAI_CM}) ==="
ENTRY_JSON=$(MCP_URL="$MCP_URL" DESC="$MCP_DESCRIPTION" python3 -c '
import json, os
print(json.dumps({"url": os.environ["MCP_URL"], "description": os.environ["DESC"]}, indent=2))')

if oc get configmap "$GENAI_CM" -n "$ODH_NS" &>/dev/null; then
    PATCH=$(KEY="$MCP_DISPLAY_KEY" VAL="$ENTRY_JSON" python3 -c '
import json, os
print(json.dumps({"data": {os.environ["KEY"]: os.environ["VAL"]}}))')
    oc patch configmap "$GENAI_CM" -n "$ODH_NS" --type=merge -p "$PATCH" >/dev/null
    success "Key '${MCP_DISPLAY_KEY}' set in existing ${GENAI_CM} (other entries kept)"
else
    oc create configmap "$GENAI_CM" -n "$ODH_NS" \
        --from-literal="${MCP_DISPLAY_KEY}=${ENTRY_JSON}" >/dev/null
    success "Created ${GENAI_CM} with key '${MCP_DISPLAY_KEY}'"
fi
info "Registered MCP servers: $(oc get configmap "$GENAI_CM" -n "$ODH_NS" -o go-template='{{range $k,$v := .data}}{{$k}} {{end}}')"

# Remove MCPServers this script created earlier under another name (renames).
# Done only now, after the new server is Ready and the key points at it.
for m in $(oc get mcpserver -n "$MCP_NAMESPACE" -l "${MANAGED_BY_KEY}=${MANAGED_BY}" -o name 2>/dev/null); do
    if [ "${m#*/}" != "$MCP_NAME" ]; then
        oc delete "$m" -n "$MCP_NAMESPACE" >/dev/null
        success "Removed earlier MCPServer ${m#*/} (renamed to ${MCP_NAME})"
    fi
done
echo ""

###############################################################################
# Step 7: Verification
###############################################################################
info "=== Step 7/7: Verification ==="
NOT_READY_COUNT=0
NOT_READY_ITEMS=()

check() {  # check <label> <condition-result 0/1> [detail]
    if [ "$2" = "0" ]; then
        echo -e "  ${GREEN}[OK]${NC} $1${3:+ ($3)}"
    else
        echo -e "  ${RED}[!!]${NC} $1${3:+ ($3)}"
        NOT_READY_COUNT=$((NOT_READY_COUNT + 1))
        NOT_READY_ITEMS+=("$1")
    fi
}
ok() { if "$@" &>/dev/null; then echo 0; else echo 1; fi; }   # set -e safe test

info "MCP server:"
R=$(oc get mcpserver "$MCP_NAME" -n "$MCP_NAMESPACE" -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null || true)
check "MCPServer ${MCP_NAMESPACE}/${MCP_NAME} Ready" "$(ok [ "$R" = "True" ])"
REPLICAS=$(oc get mcpserver "$MCP_NAME" -n "$MCP_NAMESPACE" -o jsonpath='{.status.readyReplicas}' 2>/dev/null || true)
check "Ready replicas" "$(ok [ "${REPLICAS:-0}" -ge 1 ])" "${REPLICAS:-0}"

echo ""
info "ServiceAccount permissions (system:serviceaccount:${MCP_NAMESPACE}:${MCP_SA}):"
AS="system:serviceaccount:${MCP_NAMESPACE}:${MCP_SA}"
check "can list pods in all namespaces" "$(ok oc auth can-i list pods --all-namespaces --as="$AS")"
check "cannot read Secrets" "$(ok bash -c "! oc auth can-i get secrets --all-namespaces --as='$AS'")"
check "cannot delete pods" "$(ok bash -c "! oc auth can-i delete pods --all-namespaces --as='$AS'")"

echo ""
info "Gen AI Studio:"
check "Key '${MCP_DISPLAY_KEY}' -> ${MCP_URL}" "$(ok [ "$(genai_key_url)" = "$MCP_URL" ])"
GENAI_POD=$(oc get pods -n "$ODH_NS" -o name 2>/dev/null | grep -m1 'gen-ai-ui' || true)
if [ -n "$GENAI_POD" ]; then
    # Open an MCP session from the Gen AI Studio backend pod and list the tools.
    TOOLS=$(oc exec -n "$ODH_NS" "$GENAI_POD" -- sh -c '
U="$1"; H1="Content-Type: application/json"; H2="Accept: application/json, text/event-stream"
SID=$(curl -s -m 10 -D - -o /dev/null -H "$H1" -H "$H2" "$U" \
  -d "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\",\"params\":{\"protocolVersion\":\"2025-03-26\",\"capabilities\":{},\"clientInfo\":{\"name\":\"setup-check\",\"version\":\"1\"}}}" \
  | tr -d "\r" | awk -F": " "tolower(\$1)==\"mcp-session-id\"{print \$2}")
[ -n "$SID" ] || exit 0
curl -s -m 10 -H "$H1" -H "$H2" -H "Mcp-Session-Id: $SID" "$U" -d "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/initialized\"}" >/dev/null
curl -s -m 10 -H "$H1" -H "$H2" -H "Mcp-Session-Id: $SID" "$U" -d "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/list\"}" \
  | grep -o "\"name\":\"[a-z_]*\"" | sort -u | wc -l' _ "$MCP_URL" 2>/dev/null | tr -d ' ' || true)
    check "MCP tools/list from Gen AI Studio backend" "$(ok [ "${TOOLS:-0}" -ge 1 ])" "${TOOLS:-0} tools"
else
    check "Gen AI Studio backend pod (gen-ai-ui) found in ${ODH_NS}" 1 "is genAiStudio enabled?"
fi

echo ""
info "Dashboard URL:"
echo "  https://$(oc get route data-science-gateway -n "$ODH_NS" -o jsonpath='{.spec.host}' 2>/dev/null || echo '(check manually)')"

echo ""
echo "=============================================="
if [ $NOT_READY_COUNT -eq 0 ]; then
    success "All checks passed. Total time: $(elapsed)"
else
    warn "${NOT_READY_COUNT} item(s) NOT READY. Total time: $(elapsed)"
    for item in "${NOT_READY_ITEMS[@]}"; do
        echo -e "  ${RED}[!!]${NC} ${item}"
    done
    echo "  Re-run this script to pick up where it left off."
fi
echo ""
echo "  Use it in the dashboard:"
echo "  - Gen AI studio -> AI asset endpoints -> MCP servers: '${MCP_DISPLAY_KEY}'"
echo "  - Gen AI studio -> Playground -> MCP servers: select '${MCP_DISPLAY_KEY}'"
echo "    (the model needs --enable-auto-tool-choice --tool-call-parser=gemma4)"
echo ""
echo "  Remove it again:"
echo "    curl -sL ${RAW_URL} | bash -s -- --delete"
echo "=============================================="
