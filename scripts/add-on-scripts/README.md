# Add-on Scripts

Created: 25 Nov 2026
Last modified: 04 Dec 2026

Optional scripts that set up a feature and give the cluster **sample workloads**,
so there is something to show in the dashboard during a platform walkthrough.

**Run them last**, after the main setup is complete:

| Order | Script | Purpose |
| ----- | ------ | ------- |
| 1 | [`field-source-enable-all-features-35.sh`](../field-source-enable-all-features-35.sh) | Enables all RHOAI components (required) |
| 2 | [`field-source-setup-maas-35.sh`](../field-source-setup-maas-35.sh) | Sets up Models-as-a-Service |
| 3 | **Add-on scripts (this folder)** | Set up features and fill the cluster with sample workloads |

All scripts are safe to re-run. A re-run skips anything that already exists.
They don't depend on each other, so you can run them in any order.

| Script | What you get |
| ------ | ------------ |
| [`field-source-setup-model-registry-35.sh`](field-source-setup-model-registry-35.sh) | Model registry with model `minilm-l6` (versions v1 and v2), both deployed in the `demo` project |
| [`deploy-oc-mcp-server.sh`](deploy-oc-mcp-server.sh) | One shared, read-only OpenShift MCP server that every user can select in the Gen AI Studio Playground |
| [`setup-openshift-lightspeed.sh`](setup-openshift-lightspeed.sh) | OpenShift Lightspeed, the AI assistant in the OpenShift console, ready to connect to a model served on the cluster |

---

## Model registry: `field-source-setup-model-registry-35.sh`

### 1. Log in to the cluster

Use **one** of these:

- **Web Terminal** (easiest): in the OpenShift console, click the **>_** icon in the top-right. `oc` is already logged in.
- **Your own terminal:** in the OpenShift console, click your user name → **Copy login command** → **Display token**, then run the `oc login --token=... --server=...` command shown.

Check that you're logged in:

```bash
oc whoami
```

> The script needs a **token** login (`oc whoami -t` must print a token). A kubeconfig `system:admin` login won't work.

### 2. Run the script

**Option A: straight from GitHub** (nothing to download)

```bash
curl -sL https://raw.githubusercontent.com/jingggg-wenn/rhoai-field-source-setup-guide/main/scripts/add-on-scripts/field-source-setup-model-registry-35.sh | bash
```

**Option B: from a clone of this repo**

```bash
bash scripts/add-on-scripts/field-source-setup-model-registry-35.sh
```

It takes about **3 minutes** the first time and about 1 minute on a re-run. It ends with `All checks passed`.

### 3. See it in the dashboard

The dashboard URL is printed at the end of the script.

| Where | What you see |
| ----- | ------------ |
| **AI hub** → **Models** → **Registry** → `demo-model-registry` → `minilm-l6` | The model with versions **v1** and **v2**, each with 1 deployment |
| **Projects** → `demo` → **Deployments** | `minilm-l6-v1` and `minilm-l6-v2`, both running |

### What it creates

| Item | Name |
| ---- | ---- |
| Model registry | `demo-model-registry` (default database, non-production) |
| Registered model | `minilm-l6`: a small text embedding model (384-dimension vectors) |
| Version v1 | `oci://registry.redhat.io/rhai/modelcar-all-minilm-l6-v2:1.5` |
| Version v2 | `oci://registry.redhat.io/rhai/modelcar-all-minilm-l6-v2:3.0-1793793003` |
| Project | `demo` |
| Deployments | `minilm-l6-v1`, `minilm-l6-v2` (CPU only, no GPU needed) |

### Already have a `demo` project?

That's fine. The script only adds its own objects and never changes anything else in the project. If something in `demo` (or a model in the registry) already uses one of the names above and wasn't created by this script, the script **stops before changing anything** and tells you what clashed. Re-run with a different name:

```bash
curl -sL https://raw.githubusercontent.com/jingggg-wenn/rhoai-field-source-setup-guide/main/scripts/add-on-scripts/field-source-setup-model-registry-35.sh | MODEL_NAME=minilm-l6-demo bash
```

You can also use `TARGET_NS=<project>` to deploy into a different project.

### If something goes wrong

- **Re-run the same command.** Completed steps are skipped, and the script picks up where it stopped.
- If a check still shows `[!!]`, look at the pods: `oc get pods -n demo`
- Sample output is in [`output-log/field-source-setup-model-registry-35-output.log`](../../output-log/field-source-setup-model-registry-35-output.log).

---

## Cluster-wide OpenShift MCP server: `deploy-oc-mcp-server.sh`

Deploys **one shared, read-only OpenShift MCP server** for the whole cluster and
registers it in Gen AI Studio. Every user can then select it in the AI Playground
and ask the model about live cluster state, for example *"Which pods in
redhat-ods-applications are not running?"*

It uses the same image as the **AI hub → MCP servers → openshift-mcp-server**
catalog entry and is deployed through the MCP Lifecycle Operator, the same way the
catalog's **Deploy MCP server** button does it.

### 1. Log in to the cluster

Log in as a **cluster-admin**, the same way as for the model registry script
([step 1 above](#1-log-in-to-the-cluster)), then check:

```bash
oc whoami
```

### 2. Run the script

**Option A: straight from GitHub** (nothing to download)

```bash
curl -sL https://raw.githubusercontent.com/jingggg-wenn/rhoai-field-source-setup-guide/main/scripts/add-on-scripts/deploy-oc-mcp-server.sh | bash
```

**Option B: from a clone of this repo**

```bash
bash scripts/add-on-scripts/deploy-oc-mcp-server.sh
```

It takes about **1 minute**. It ends with `All checks passed`.

### 3. See it in the dashboard

| Where | What you see |
| ----- | ------------ |
| **Gen AI studio** → **AI asset endpoints** → **MCP servers** | `OpenShift-MCP-Cluster-Read-Only`, status healthy |
| **Gen AI studio** → **Playground** → MCP servers | `OpenShift-MCP-Cluster-Read-Only` can be selected |
| **AI hub** → **MCP servers** → **Deployments** (project `mcp-shared`) | `openshift-mcp-readonly`, Ready |

> **The model must support tool calling.** Deploy Gemma 4 with the custom runtime
> arguments `--enable-auto-tool-choice` and `--tool-call-parser=gemma4`. Without
> them the Playground fails with `"auto" tool choice requires
> --enable-auto-tool-choice and --tool-call-parser to be set`.

### What it creates

| Item | Name |
| ---- | ---- |
| MCP Lifecycle Operator | DSC component `mcplifecycleoperator` set to `Managed` (only if it isn't already) |
| Project | `mcp-shared` |
| ServiceAccount | `mcp-cluster-viewer` |
| ClusterRoleBinding | `mcp-cluster-viewer-mcp-shared` → ClusterRole `view` |
| Server settings | ConfigMap `openshift-mcp-server-config`: `read_only = true`, toolsets `core` + `config`, `cluster_auth_mode = "kubeconfig"` |
| MCP server | MCPServer `openshift-mcp-readonly`, image `registry.redhat.io/openshift-mcp-tech-preview/openshift-mcp-server-rhel9:0.4` |
| Gen AI Studio entry | Key `OpenShift-MCP-Cluster-Read-Only` in ConfigMap `gen-ai-aa-mcp-servers` (`redhat-ods-applications`), URL `http://openshift-mcp-readonly.mcp-shared.svc.cluster.local:8080/mcp` |

### What users can and can't do with it

| Can | Can't |
| --- | ----- |
| List and read pods, logs, events, deployments and other resources in **every** namespace | Read Secrets (blocked by the `view` role **and** by the server itself) |
| | Create, change or delete anything (no write tools are exposed) |
| | Get more access by sending their own token: the server always acts as `mcp-cluster-viewer` |

> **The endpoint has no authentication inside the cluster.** Anyone who can reach
> the service, or select the entry in the Playground, gets the read access above.
> Use it on workshop and demo clusters only.

### Already have an MCP server registered?

That's fine. `gen-ai-aa-mcp-servers` is one shared ConfigMap for every MCP server
in Gen AI Studio, and the script only adds or updates **its own key**; other
entries are kept. If an object with one of the names above already exists and
wasn't created by this script, the script **stops before changing anything** and
tells you what clashed. Re-run with different names:

```bash
curl -sL https://raw.githubusercontent.com/jingggg-wenn/rhoai-field-source-setup-guide/main/scripts/add-on-scripts/deploy-oc-mcp-server.sh | MCP_NAMESPACE=mcp-shared-2 MCP_DISPLAY_KEY=OpenShift-MCP-2 bash
```

### Remove it

```bash
curl -sL https://raw.githubusercontent.com/jingggg-wenn/rhoai-field-source-setup-guide/main/scripts/add-on-scripts/deploy-oc-mcp-server.sh | bash -s -- --delete
```

This removes only what the script created: its Gen AI Studio key (other entries
are kept), the ClusterRoleBinding, and the `mcp-shared` project. The MCP Lifecycle
Operator stays enabled.

### If something goes wrong

- **Re-run the same command.** It's safe, and a healthy server isn't restarted.
- If the MCPServer isn't Ready, the script prints its conditions. Also check
  `oc get mcpserver,pods -n mcp-shared`.
- Sample output is in [`output-log/deploy-oc-mcp-server-output.log`](../../output-log/deploy-oc-mcp-server-output.log).

---

## OpenShift Lightspeed: `setup-openshift-lightspeed.sh`

Installs **OpenShift Lightspeed**, the AI assistant built into the OpenShift web
console, and prepares it to use a model served on this cluster by OpenShift AI.
Once connected, every console user gets a chat panel that answers OpenShift
questions from Red Hat documentation and can read live cluster state, for example
*"How many pods are running in user2?"*

The script installs and prepares everything **except the model connection**. You
choose the model and connect it yourself in [Connect a model](#connect-a-model)
(one Secret and one OLSConfig). Until then, nothing appears in the console.

### 1. Log in to the cluster

Log in as a **cluster-admin**, the same way as for the model registry script
([step 1 above](#1-log-in-to-the-cluster)), then check:

```bash
oc whoami
```

### 2. Run the script

**Option A: straight from GitHub** (nothing to download)

```bash
curl -sL https://raw.githubusercontent.com/jingggg-wenn/rhoai-field-source-setup-guide/main/scripts/add-on-scripts/setup-openshift-lightspeed.sh | bash
```

**Option B: from a clone of this repo**

```bash
bash scripts/add-on-scripts/setup-openshift-lightspeed.sh
```

It takes about **1 minute**. It ends with `All checks passed` and
`No OLSConfig yet: no model connected (expected after a first run)`.

If Lightspeed is already installed (by hand, from OperatorHub, or in another
namespace), the script finds it, reuses it, and only adds what's missing. If a
model is already connected, it reports that and leaves it alone.

### What it creates

| Item | Name |
| ---- | ---- |
| Project | `openshift-lightspeed` |
| OperatorGroup | `openshift-lightspeed` (only if the project has none) |
| Subscription | `lightspeed-operator`: Red Hat Operators catalog, channel `stable`, automatic updates (only if not already subscribed) |
| CA bundle | ConfigMap `service-ca-bundle`: OpenShift fills it with the cluster's service CA, so Lightspeed can verify the certificate of a model served inside the cluster |

**Not created:** the LLM credentials Secret and the OLSConfig. You create them in
the next section.

### Connect a model

Lightspeed needs a model with an OpenAI-compatible `/v1` endpoint. This example uses
Gemma 4, deployed from the model catalog as in the basic inference workshop (any
model served by OpenShift AI works the same way).

> **Use a model that will stay up.** If the model is deleted or stopped, Lightspeed
> stops answering. Don't point it at a workshop participant's personal deployment;
> serve one in a project nobody cleans up. Larger models give better answers; Gemma 4
> E4B handles short questions and single tool calls well.

**1. Find the model's in-cluster endpoint and name.**

```bash
oc get llminferenceservice -A
```

```
NAMESPACE   NAME                     URL                                    READY
user2       redhataigemma-4-e4b-it   https://maas.apps.../user2/...         True
```

Set the values for your model (`NAME` is also the model name the endpoint serves):

```bash
MODEL_NS=user2
MODEL_NAME=redhataigemma-4-e4b-it
MODEL_URL="https://${MODEL_NAME}-kserve-workload-svc.${MODEL_NS}.svc.cluster.local:8000/v1"
```

This is the model's internal service. It needs no API key, and its certificate is
signed by the service CA that the script put in `service-ca-bundle`.

**2. Create the credentials Secret.** Lightspeed always requires a token, even when
the endpoint doesn't check it, so any non-empty value works for the internal service:

```bash
oc create secret generic rhoai-api-keys -n openshift-lightspeed \
  --from-literal=apitoken=no-auth-required
```

**3. Create the OLSConfig.** The URL must end with `/v1`.

```bash
cat <<EOF | oc apply -f -
apiVersion: ols.openshift.io/v1alpha1
kind: OLSConfig
metadata:
  name: cluster
spec:
  llm:
    providers:
    - name: red_hat_openshift_ai
      type: rhoai_vllm
      url: ${MODEL_URL}
      credentialsSecretRef:
        name: rhoai-api-keys
      models:
      - name: ${MODEL_NAME}
  ols:
    defaultProvider: red_hat_openshift_ai
    defaultModel: ${MODEL_NAME}
    additionalCAConfigMapRef:
      name: service-ca-bundle
EOF
```

**4. Wait for it to start.** It takes **2 to 6 minutes**, mostly loading the
built-in index of Red Hat documentation. The app server may restart
once or twice while it waits; that's normal.

```bash
oc get pods -n openshift-lightspeed
oc get olsconfig cluster -o jsonpath='{range .status.conditions[*]}{.type}={.status}{"\n"}{end}'
```

`ApiReady=True` and `ConsolePluginReady=True` mean it's ready. On OpenShift 4.x,
`AgenticConsolePluginReady` and `AlertsAdapterReady` stay `False`
(`requires OpenShift 5.0 or newer`); that's expected and doesn't affect the chat.

Re-run the script to check everything in one go: its verification now includes the
OLSConfig.

**5. Open it.** Hard-refresh the OpenShift console. The Lightspeed icon appears in the
bottom-right corner. Try *"What is a Route?"* (documentation) and *"How many pods are
running in user2?"* (live cluster data, through Lightspeed's own OpenShift MCP server).

#### Using the MaaS endpoint instead

To go through Models-as-a-Service instead of the internal service, use the model's
MaaS URL with `/v1` appended and a real MaaS API key:

```bash
oc create secret generic rhoai-api-keys -n openshift-lightspeed \
  --from-literal=apitoken=<your-maas-api-key>
# OLSConfig url: https://maas.apps.<cluster-domain>/<project>/<model>/v1
```

`additionalCAConfigMapRef` isn't needed if the cluster's ingress certificate is
publicly trusted (it is on Red Hat Demo Platform clusters).

#### Change or disconnect the model

- **Change the model:** edit `url` and `models[].name` / `defaultModel` with
  `oc edit olsconfig cluster`. The operator rolls out the change.
- **Disconnect:** `oc delete olsconfig cluster` (the operator removes the app server
  and the console plugin), then `oc delete secret rhoai-api-keys -n openshift-lightspeed`.

### Remove it

Disconnect the model first (see above), then:

```bash
curl -sL https://raw.githubusercontent.com/jingggg-wenn/rhoai-field-source-setup-guide/main/scripts/add-on-scripts/setup-openshift-lightspeed.sh | bash -s -- --delete
```

This removes only what the script created: the Subscription, the operator it
installed, and the `openshift-lightspeed` project. If an OLSConfig still exists, the
script stops and tells you to delete it first, so Lightspeed is never left without its
operator. The `olsconfigs.ols.openshift.io` CRD stays (OLM never deletes CRDs).

### If something goes wrong

- **Re-run the same command.** It's safe, and anything already installed is reused.
- **Operator doesn't install:** `oc get subscription,installplan,csv -n openshift-lightspeed`
- **`ApiReady` stays `False`:** check the app server logs:
  `oc logs -n openshift-lightspeed deploy/lightspeed-app-server -c lightspeed-service-api --tail=50`.
  `Solr not ready` in the first few minutes is normal. A certificate error means the
  URL host isn't the model's `-kserve-workload-svc` service, or `additionalCAConfigMapRef`
  is missing.
- **No chat icon:** hard-refresh the console; check that `lightspeed-console-plugin` is
  listed in `oc get console.operator cluster -o jsonpath='{.spec.plugins}'`.
- Sample output is in [`output-log/setup-openshift-lightspeed-output.log`](../../output-log/setup-openshift-lightspeed-output.log).
