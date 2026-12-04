#!/bin/bash
###############################################################################
# setup-openshift-lightspeed.sh
#
# Install the OpenShift Lightspeed Operator (the AI assistant built into the
# OpenShift web console) and prepare everything it needs to talk to a model
# served on this cluster by Red Hat OpenShift AI.
#
# The script deliberately STOPS SHORT of connecting a model. Lightspeed only
# deploys its service (app server, console chat plugin, docs index, MCP
# server) once an OLSConfig custom resource names an LLM provider. Pick the
# model endpoint yourself and follow "Connect a model" in
# scripts/add-on-scripts/README.md (one Secret + one OLSConfig).
#
# Target: OpenShift 4.22+ (RHOAI 3.5.2 for the model; CPU only, no GPU needed
#         for Lightspeed itself)
#
# --------------------------------------------------------------------------
# What gets created
# --------------------------------------------------------------------------
#
#   Namespace     : openshift-lightspeed  (label openshift.io/cluster-monitoring)
#   OperatorGroup : openshift-lightspeed  (targets its own namespace only)
#   Subscription  : lightspeed-operator   (redhat-operators, channel stable,
#                                          Automatic approval)
#   ConfigMap     : service-ca-bundle     (OpenShift injects the service CA
#                                          into key service-ca.crt; used by
#                                          OLSConfig additionalCAConfigMapRef
#                                          to trust in-cluster model endpoints)
#
#   NOT created (manual, see README): LLM credentials Secret, OLSConfig.
#
# --------------------------------------------------------------------------
# Key design decisions
# --------------------------------------------------------------------------
#
# 1. Detect before install.
#    Step 1 looks for an existing lightspeed-operator Subscription in ANY
#    namespace, an existing OperatorGroup, and an existing OLSConfig. Anything
#    already there is reused and reported, never replaced. If the operator was
#    installed by hand (or by OperatorHub) in another namespace, the script
#    works in that namespace instead of installing a second copy.
#
# 2. Standalone and order-independent.
#    It shares no objects with the other scripts in this repo (model
#    registry, deploy-oc-mcp-server.sh), so it can run before or after them.
#    It doesn't need RHOAI to install; RHOAI is only needed to serve the model
#    you connect afterwards. The operator deploys its OWN openshift-mcp-server
#    inside openshift-lightspeed, separate from the one in mcp-shared.
#
# 3. Exactly one OperatorGroup.
#    OLM breaks if a namespace has two OperatorGroups. One is created only if
#    the namespace has none; an existing one is reused. More than one aborts.
#
# 4. Service CA trust, not insecure TLS.
#    vLLM endpoints served by RHOAI (KServe) use certificates signed by the
#    OpenShift service CA. The service-ca-bundle ConfigMap is filled by
#    OpenShift itself, so Lightspeed verifies the model's certificate.
#
# 5. No clashes, clean removal.
#    Everything this script creates is labelled
#    app.kubernetes.io/managed-by=setup-openshift-lightspeed. A ConfigMap
#    named service-ca-bundle that exists without the label and without the
#    service-CA annotation is a clash: the script aborts before changing
#    anything. --delete removes only labelled objects (plus the CSV that its
#    own Subscription installed), and refuses while an OLSConfig exists, so
#    the operator is never removed from under a running Lightspeed.
#
# --------------------------------------------------------------------------
# Execution order
# --------------------------------------------------------------------------
#
#   Step  | What                                          | Risk
#   ------|-----------------------------------------------|------------------
#    1    | Prerequisites + existing-install check        | None
#    2    | Namespace + OperatorGroup                     | None
#    3    | Subscription (skipped if already subscribed)  | None
#    4    | Wait for the operator (CSV, CRD, controller)  | None
#    5    | Service CA bundle for in-cluster models       | None
#    6    | Verification + how to connect a model         | None
#
# All steps are idempotent. Safe to re-run at any time.
#
# --------------------------------------------------------------------------
# Usage
# --------------------------------------------------------------------------
#
#   bash setup-openshift-lightspeed.sh            # install / check
#   bash setup-openshift-lightspeed.sh --delete   # remove it again
#
#   # Straight from GitHub:
#   curl -sL <raw-url> | bash
#   curl -sL <raw-url> | bash -s -- --delete
#
#   Overridable variables (defaults):
#     LS_NAMESPACE   openshift-lightspeed
#     LS_CHANNEL     stable
#
# --------------------------------------------------------------------------
# Prerequisites
# --------------------------------------------------------------------------
#
#   - oc login completed with cluster-admin
#   - Red Hat Operators catalog (redhat-operators) available
#   - To connect a model afterwards: a model served with an OpenAI-compatible
#     /v1 endpoint (for example Gemma deployed from the RHOAI model catalog)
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
LS_NAMESPACE="${LS_NAMESPACE:-openshift-lightspeed}"
LS_CHANNEL="${LS_CHANNEL:-stable}"

LS_PACKAGE="lightspeed-operator"
LS_CATALOG="redhat-operators"
LS_CATALOG_NS="openshift-marketplace"
LS_CRD="olsconfigs.ols.openshift.io"
LS_CA_CM="service-ca-bundle"

# Ownership marker: every object this script creates carries it.
MANAGED_BY_KEY="app.kubernetes.io/managed-by"
MANAGED_BY="setup-openshift-lightspeed"

RAW_URL="https://raw.githubusercontent.com/jingggg-wenn/rhoai-field-source-setup-guide/main/scripts/add-on-scripts/setup-openshift-lightspeed.sh"

MODE="deploy"
[[ "${1:-}" == "--delete" ]] && MODE="delete"

echo "=============================================="
echo " RHOAI 3.5.2 Field Source -- OpenShift Lightspeed"
echo "=============================================="
echo ""
if [ "$MODE" = "deploy" ]; then
    echo -e "${BOLD}  Step  | What                                         | Risk${NC}"
    echo -e "${BOLD}  ------|----------------------------------------------|-----------------${NC}"
    echo "   1    | Prerequisites + existing-install check       | None"
    echo "   2    | Namespace + OperatorGroup                    | None"
    echo "   3    | Subscription (skipped if already subscribed) | None"
    echo "   4    | Wait for the operator (CSV, CRD, controller) | None"
    echo "   5    | Service CA bundle for in-cluster models      | None"
    echo "   6    | Verification + how to connect a model        | None"
    echo ""
fi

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
# Helper: find_subscription -- "<namespace>/<name>" of the first Subscription
# for the lightspeed-operator package in any namespace (empty if none)
###############################################################################
find_subscription() {
    oc get subscriptions.operators.coreos.com -A \
        -o jsonpath="{range .items[?(@.spec.name==\"${LS_PACKAGE}\")]}{.metadata.namespace}/{.metadata.name}{\"\\n\"}{end}" \
        2>/dev/null | head -1
}

# Helper: olsconfig_exists -- true if the OLSConfig CRD and CR "cluster" exist
olsconfig_exists() {
    oc get crd "$LS_CRD" &>/dev/null && oc get olsconfig cluster &>/dev/null
}

###############################################################################
# Step 1: Prerequisites + existing-install check
###############################################################################
[ "$MODE" = "deploy" ] && info "=== Step 1/6: Prerequisites + existing-install check ==="

if ! oc whoami &>/dev/null; then
    error "oc login required"
    exit 1
fi
if ! oc auth can-i '*' '*' --all-namespaces &>/dev/null; then
    error "User '$(oc whoami)' is not cluster-admin. Log in as a cluster-admin."
    exit 1
fi
success "Logged in as $(oc whoami) on $(oc whoami --show-server)"

# Reuse an existing installation, wherever it is.
EXISTING_SUB=$(find_subscription)
SUB_NAME="$LS_PACKAGE"
if [ -n "$EXISTING_SUB" ]; then
    if [ "${EXISTING_SUB%%/*}" != "$LS_NAMESPACE" ]; then
        info "Lightspeed is already subscribed in namespace '${EXISTING_SUB%%/*}' -- using that namespace"
        LS_NAMESPACE="${EXISTING_SUB%%/*}"
    fi
    SUB_NAME="${EXISTING_SUB#*/}"
fi
info "Mode: ${MODE} | Namespace: ${LS_NAMESPACE} | Package: ${LS_PACKAGE} (${LS_CATALOG}, channel ${LS_CHANNEL})"

###############################################################################
# --delete: remove only what this script created
###############################################################################
if [ "$MODE" = "delete" ]; then
    info "=== Removing OpenShift Lightspeed Operator ==="
    if olsconfig_exists; then
        error "OLSConfig 'cluster' still exists. Lightspeed is configured and running."
        echo "  Remove it first (the operator cleans up the app server and console plugin),"
        echo "  then re-run --delete:"
        echo "    oc delete olsconfig cluster"
        echo "    oc delete secret <llm-credentials-secret> -n ${LS_NAMESPACE}"
        exit 1
    fi
    if [ -n "$EXISTING_SUB" ] && [ "$(owner_state subscriptions.operators.coreos.com "$SUB_NAME" "$LS_NAMESPACE")" = "ours" ]; then
        CSV=$(oc get subscriptions.operators.coreos.com "$SUB_NAME" -n "$LS_NAMESPACE" \
            -o jsonpath='{.status.installedCSV}' 2>/dev/null || true)
        oc delete subscriptions.operators.coreos.com "$SUB_NAME" -n "$LS_NAMESPACE" >/dev/null
        success "Deleted Subscription ${SUB_NAME}"
        if [ -n "$CSV" ] && oc get csv "$CSV" -n "$LS_NAMESPACE" &>/dev/null; then
            oc delete csv "$CSV" -n "$LS_NAMESPACE" >/dev/null
            success "Deleted CSV ${CSV} (operator removed)"
        fi
    elif [ -n "$EXISTING_SUB" ]; then
        info "Subscription ${EXISTING_SUB} not created by this script -- left as is"
    else
        info "No Lightspeed Subscription found"
    fi
    case "$(owner_state namespace "$LS_NAMESPACE")" in
        ours)
            oc delete namespace "$LS_NAMESPACE" --wait=false >/dev/null
            success "Deleting namespace ${LS_NAMESPACE} (OperatorGroup and ConfigMap go with it)" ;;
        foreign)
            for obj in "operatorgroup/${LS_NAMESPACE}" "configmap/${LS_CA_CM}"; do
                if [ "$(owner_state "${obj%%/*}" "${obj#*/}" "$LS_NAMESPACE")" = "ours" ]; then
                    oc delete "$obj" -n "$LS_NAMESPACE" >/dev/null
                    success "Deleted ${obj} (namespace ${LS_NAMESPACE} not ours -- kept)"
                fi
            done ;;
        free)
            info "Namespace ${LS_NAMESPACE} does not exist -- nothing to delete" ;;
    esac
    info "The OLSConfig CRD is left in place (OLM never deletes CRDs). Remove it with:"
    echo "    oc delete crd ${LS_CRD}"
    echo ""
    success "Done. Total time: $(elapsed)"
    exit 0
fi

# Catalog: the package and channel must be available.
if ! oc get packagemanifest "$LS_PACKAGE" -n "$LS_CATALOG_NS" &>/dev/null; then
    error "Package '${LS_PACKAGE}' not found in the operator catalogs. Is '${LS_CATALOG}' healthy?"
    echo "    oc get catalogsource ${LS_CATALOG} -n ${LS_CATALOG_NS}"
    exit 1
fi
CHANNEL_CSV=$(oc get packagemanifest "$LS_PACKAGE" -n "$LS_CATALOG_NS" \
    -o jsonpath="{.status.channels[?(@.name==\"${LS_CHANNEL}\")].currentCSV}" 2>/dev/null || true)
if [ -z "$CHANNEL_CSV" ]; then
    error "Channel '${LS_CHANNEL}' not found for ${LS_PACKAGE}. Available:"
    oc get packagemanifest "$LS_PACKAGE" -n "$LS_CATALOG_NS" \
        -o jsonpath='{range .status.channels[*]}    {.name} -> {.currentCSV}{"\n"}{end}'
    exit 1
fi
success "Catalog: ${LS_PACKAGE} channel ${LS_CHANNEL} -> ${CHANNEL_CSV}"

OCP_VERSION=$(oc get clusterversion version -o jsonpath='{.status.desired.version}' 2>/dev/null || echo unknown)
success "OpenShift ${OCP_VERSION}"

# Report what is already there.
if [ -n "$EXISTING_SUB" ]; then
    INSTALLED_CSV=$(oc get subscriptions.operators.coreos.com "$SUB_NAME" -n "$LS_NAMESPACE" \
        -o jsonpath='{.status.installedCSV}' 2>/dev/null || true)
    success "Operator already subscribed: ${EXISTING_SUB} (installed: ${INSTALLED_CSV:-pending}) -- will reuse"
else
    info "Operator not installed yet -- will install"
fi
if olsconfig_exists; then
    success "OLSConfig 'cluster' already exists (a model is connected) -- left unchanged"
fi

# Name-clash check: abort before changing anything.
CLASHES=()
OG_COUNT=0
if oc get namespace "$LS_NAMESPACE" &>/dev/null; then
    OG_COUNT=$(oc get operatorgroup -n "$LS_NAMESPACE" --no-headers 2>/dev/null | wc -l | tr -d ' ')
    [ "$OG_COUNT" -gt 1 ] && CLASHES+=("${OG_COUNT} OperatorGroups in ${LS_NAMESPACE} (OLM allows only one)")
    if [ "$(owner_state configmap "$LS_CA_CM" "$LS_NAMESPACE")" = "foreign" ]; then
        INJECT=$(oc get configmap "$LS_CA_CM" -n "$LS_NAMESPACE" \
            -o jsonpath='{.metadata.annotations.service\.beta\.openshift\.io/inject-cabundle}' 2>/dev/null || true)
        [ "$INJECT" = "true" ] || CLASHES+=("ConfigMap ${LS_CA_CM} in ${LS_NAMESPACE} (not a service-CA bundle)")
    fi
fi
if [ ${#CLASHES[@]} -gt 0 ]; then
    error "Clash -- these already exist and were not created by this script:"
    for c in "${CLASHES[@]}"; do echo -e "  ${RED}[!!]${NC} ${c}"; done
    echo "  Nothing was changed. Fix the items above, or use another namespace:"
    echo "    LS_NAMESPACE=my-lightspeed bash $(basename "${BASH_SOURCE[0]:-setup-openshift-lightspeed.sh}")"
    exit 1
fi
success "No clashes"
echo ""

###############################################################################
# Step 2: Namespace + OperatorGroup
###############################################################################
info "=== Step 2/6: Namespace + OperatorGroup ==="
if [ "$(owner_state namespace "$LS_NAMESPACE")" = "foreign" ]; then
    success "Namespace ${LS_NAMESPACE} exists (not created by this script) -- left unchanged"
else
    oc apply -f - >/dev/null <<EOF
apiVersion: v1
kind: Namespace
metadata:
  name: ${LS_NAMESPACE}
  labels:
    ${MANAGED_BY_KEY}: ${MANAGED_BY}
    openshift.io/cluster-monitoring: "true"
  annotations:
    openshift.io/display-name: "OpenShift Lightspeed"
    openshift.io/description: "OpenShift Lightspeed Operator and service (created by ${MANAGED_BY}.sh)"
EOF
    success "Namespace ${LS_NAMESPACE}"
fi

if [ "$OG_COUNT" -ge 1 ]; then
    success "OperatorGroup $(oc get operatorgroup -n "$LS_NAMESPACE" -o jsonpath='{.items[0].metadata.name}') already exists -- reused"
else
    oc apply -f - >/dev/null <<EOF
apiVersion: operators.coreos.com/v1
kind: OperatorGroup
metadata:
  name: ${LS_NAMESPACE}
  namespace: ${LS_NAMESPACE}
  labels:
    ${MANAGED_BY_KEY}: ${MANAGED_BY}
spec:
  targetNamespaces:
    - ${LS_NAMESPACE}
EOF
    success "OperatorGroup ${LS_NAMESPACE} (targets ${LS_NAMESPACE})"
fi
echo ""

###############################################################################
# Step 3: Subscription
###############################################################################
info "=== Step 3/6: Subscription ==="
if [ -n "$EXISTING_SUB" ]; then
    SUB_CHANNEL=$(oc get subscriptions.operators.coreos.com "$SUB_NAME" -n "$LS_NAMESPACE" -o jsonpath='{.spec.channel}' 2>/dev/null || true)
    SUB_APPROVAL=$(oc get subscriptions.operators.coreos.com "$SUB_NAME" -n "$LS_NAMESPACE" -o jsonpath='{.spec.installPlanApproval}' 2>/dev/null || true)
    success "Subscription ${SUB_NAME} already exists (channel ${SUB_CHANNEL:-default}, approval ${SUB_APPROVAL:-Automatic}) -- left unchanged"
    if [ "$SUB_APPROVAL" = "Manual" ]; then
        PENDING=$(oc get installplan -n "$LS_NAMESPACE" -o jsonpath='{range .items[?(@.spec.approved==false)]}{.metadata.name} {end}' 2>/dev/null || true)
        [ -n "$PENDING" ] && warn "Manual approval: InstallPlan(s) waiting for approval: ${PENDING}"
    fi
else
    oc apply -f - >/dev/null <<EOF
apiVersion: operators.coreos.com/v1alpha1
kind: Subscription
metadata:
  name: ${SUB_NAME}
  namespace: ${LS_NAMESPACE}
  labels:
    ${MANAGED_BY_KEY}: ${MANAGED_BY}
spec:
  channel: ${LS_CHANNEL}
  name: ${LS_PACKAGE}
  source: ${LS_CATALOG}
  sourceNamespace: ${LS_CATALOG_NS}
  installPlanApproval: Automatic
EOF
    success "Subscription ${SUB_NAME} (channel ${LS_CHANNEL}, Automatic approval)"
fi
echo ""

###############################################################################
# Step 4: Wait for the operator
###############################################################################
info "=== Step 4/6: Wait for the operator ==="
wait_for 300 "Subscription has an installed CSV" \
    "oc get subscriptions.operators.coreos.com ${SUB_NAME} -n ${LS_NAMESPACE} -o jsonpath='{.status.installedCSV}' | grep -q ." \
    || { error "No CSV installed. Check: oc get subscription,installplan -n ${LS_NAMESPACE}"; exit 1; }
CSV=$(oc get subscriptions.operators.coreos.com "$SUB_NAME" -n "$LS_NAMESPACE" -o jsonpath='{.status.installedCSV}')
wait_for 420 "CSV ${CSV} Succeeded" \
    "oc get csv ${CSV} -n ${LS_NAMESPACE} -o jsonpath='{.status.phase}' | grep -qx Succeeded" \
    || { error "CSV ${CSV} did not succeed: $(oc get csv "$CSV" -n "$LS_NAMESPACE" -o jsonpath='{.status.phase}: {.status.message}' 2>/dev/null)"; exit 1; }
wait_for 120 "CRD ${LS_CRD}" "oc get crd ${LS_CRD}" \
    || { error "OLSConfig CRD did not appear"; exit 1; }
wait_for 180 "Operator controller available" \
    "oc get deployment lightspeed-operator-controller-manager -n ${LS_NAMESPACE} -o jsonpath='{.status.availableReplicas}' | grep -q '[1-9]'" \
    || { error "lightspeed-operator-controller-manager not available. Check: oc get pods -n ${LS_NAMESPACE}"; exit 1; }
echo ""

###############################################################################
# Step 5: Service CA bundle for in-cluster model endpoints
###############################################################################
info "=== Step 5/6: Service CA bundle for in-cluster models ==="
if [ "$(owner_state configmap "$LS_CA_CM" "$LS_NAMESPACE")" = "foreign" ]; then
    success "ConfigMap ${LS_CA_CM} already exists with service-CA injection -- reused"
else
    # Apply only metadata: OpenShift's service-ca operator fills data.service-ca.crt.
    oc apply -f - >/dev/null <<EOF
apiVersion: v1
kind: ConfigMap
metadata:
  name: ${LS_CA_CM}
  namespace: ${LS_NAMESPACE}
  labels:
    ${MANAGED_BY_KEY}: ${MANAGED_BY}
  annotations:
    service.beta.openshift.io/inject-cabundle: "true"
EOF
    success "ConfigMap ${LS_CA_CM} (service.beta.openshift.io/inject-cabundle=true)"
fi
wait_for 60 "Service CA injected into ${LS_CA_CM}" \
    "oc get configmap ${LS_CA_CM} -n ${LS_NAMESPACE} -o jsonpath='{.data.service-ca\.crt}' | grep -q 'BEGIN CERTIFICATE'" \
    || warn "Service CA not injected yet. Check: oc get configmap ${LS_CA_CM} -n ${LS_NAMESPACE} -o yaml"
echo ""

###############################################################################
# Step 6: Verification
###############################################################################
info "=== Step 6/6: Verification ==="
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

info "Operator:"
PHASE=$(oc get csv "$CSV" -n "$LS_NAMESPACE" -o jsonpath='{.status.phase}' 2>/dev/null || true)
check "CSV ${CSV}" "$(ok [ "$PHASE" = "Succeeded" ])" "${PHASE:-missing}"
check "CRD ${LS_CRD}" "$(ok oc get crd "$LS_CRD")"
AVAIL=$(oc get deployment lightspeed-operator-controller-manager -n "$LS_NAMESPACE" -o jsonpath='{.status.availableReplicas}' 2>/dev/null || true)
check "lightspeed-operator-controller-manager available" "$(ok [ "${AVAIL:-0}" -ge 1 ])" "${AVAIL:-0} replica(s)"

echo ""
info "Model connection prep:"
check "ConfigMap ${LS_CA_CM} has service-ca.crt" \
    "$(ok bash -c "oc get configmap ${LS_CA_CM} -n ${LS_NAMESPACE} -o jsonpath='{.data.service-ca\.crt}' | grep -q 'BEGIN CERTIFICATE'")"

echo ""
info "Lightspeed service:"
LS_CONNECTED=false
if olsconfig_exists; then
    LS_CONNECTED=true
    API=$(oc get olsconfig cluster -o jsonpath='{.status.conditions[?(@.type=="ApiReady")].status}' 2>/dev/null || true)
    PLUGIN=$(oc get olsconfig cluster -o jsonpath='{.status.conditions[?(@.type=="ConsolePluginReady")].status}' 2>/dev/null || true)
    MODEL=$(oc get olsconfig cluster -o jsonpath='{.spec.ols.defaultProvider}/{.spec.ols.defaultModel}' 2>/dev/null || true)
    check "OLSConfig cluster: ApiReady" "$(ok [ "$API" = "True" ])" "${MODEL}"
    check "OLSConfig cluster: ConsolePluginReady" "$(ok [ "$PLUGIN" = "True" ])"
else
    echo -e "  ${YELLOW}[--]${NC} No OLSConfig yet: no model connected (expected after a first run)"
fi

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
if [ "$LS_CONNECTED" = "true" ]; then
    echo "  Lightspeed is connected. Refresh the OpenShift console and click the"
    echo "  Lightspeed icon in the bottom-right corner."
else
    echo "  Next: connect a model (Secret + OLSConfig). Steps:"
    echo "    https://github.com/jingggg-wenn/rhoai-field-source-setup-guide/tree/main/scripts/add-on-scripts#connect-a-model"
    echo ""
    echo "  Quick version, for a model served by RHOAI in project <project>:"
    echo "    oc get svc -n <project> | grep workload-svc        # <model>-kserve-workload-svc"
    echo "    URL: https://<model>-kserve-workload-svc.<project>.svc.cluster.local:8000/v1"
    echo "    OLSConfig: type rhoai_vllm, additionalCAConfigMapRef: ${LS_CA_CM}"
fi
echo ""
echo "  Remove it again:"
echo "    curl -sL ${RAW_URL} | bash -s -- --delete"
echo "=============================================="
