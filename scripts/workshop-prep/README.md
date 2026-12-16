# Workshop Preparation Scripts (Administrators)

Created: 04 Nov 2026  
Last modified: 16 Dec 2026
Last verified run: 16 Dec 2026, on RHOAI 3.5.2 (OpenShift 4.22)

Scripts that prepare a Field Source OpenShift AI (RHOAI 3.5) cluster for a
hands-on workshop. Each participant gets their own **Workbench** and **Showroom**
(lab guide), and both live in one OpenShift AI project named after the user's
Keycloak username (`user1`, `user2`, ...).

> **Run these scripts from your own terminal, already logged in to the cluster.**
> Log in with `oc login` as a cluster-admin before you start; the scripts do not
> log in for you and stop if `oc` is not logged in. Do not use the OpenShift Web
> Terminal: the optional `spin-up-workernodes.sh` can wait up to 15 minutes, and
> `deploy-showroom.sh` changes the cluster's ingress settings, either of which can
> end a Web Terminal session part-way through.

## Before you start: order the environment

Order the Field Source base environment from the
[Red Hat Demo Platform (RHDP)](https://demo.redhat.com) with these settings: **Field Sourced Content - OpenShift (Shared Clusters)**

> **Order it with the OPEN environment enabled** (tick **Enable OPEN Environment?**).
>
> Without it, the vCPU limit for **G and VT instance types** (the GPU nodes) can
> be as low as **64 vCPU**, which leaves little room for GPU nodes. Worker nodes
> (`m5a.4xlarge`) are a different instance type and do not count toward this limit.

> **Leave OpenShift AI unticked** under **Select Base Workloads** (outlined in
> red below). RHOAI is installed in [step 0](#step-0-install-rhoai-operatorsh)
> instead, pinned to the tested version (3.5.2), so a newer RHOAI release cannot
> change the environment.

![Field Source order form](../../images/img-env-provision.png)

| Field                          | Value                                                             | Notes                                                                                                                               |
| ------------------------------ | ----------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------- |
| Cloud Provider                 | `aws`                                                             |                                                                                                                                     |
| cluster_size                   | `multinode`                                                       | Not SNO. The workshop scripts expect worker MachineSets.                                                                            |
| OpenShift Version              | `4.22`                                                            |                                                                                                                                     |
| OpenShift Worker count         | `5`                                                               | Size this for your user count. See [Sizing](#sizing-how-many-worker-nodes).                                                         |
| OpenShift Worker instance type | `m5a.4xlarge`                                                     | 16 vCPU, 64 GiB. The sizing guide assumes this type.                                                                                |
| Enable OPEN Environment?       | **checked**                                                       | Avoids the lower G/VT (GPU) vCPU limit. See the note below.                                                                         |
| Select Base Workloads          | **OpenShift AI unchecked**; Ansible Automation Platform unchecked | RHOAI is installed by [step 0](#step-0-install-rhoai-operatorsh), pinned to a specific version with Manual upgrade approval needed. |
| Create users on cluster?       | checked, `30`                                                     | Creates `user1`..`user30` in Keycloak. 30 is the maximum for this env.                                                              |

> **Note: G/VT vCPU limit.** Without the OPEN environment, the vCPU limit for
> G and VT instance types can be as low as **64 vCPU**. Each GPU node in
> [step 3](#step-3-gpu_machineset_hardwareprofilessh) is a `g6.2xlarge` (G type,
> 8 vCPU), so this limit caps how many GPU nodes you can run. If you plan to
> provision more GPU nodes, you might need to increase the vCPU limit. Otherwise
> new GPU machines stay in `Provisioning` or `Failed` with a quota error
> (`oc get machines -n openshift-machine-api`). Worker nodes (`m5a.4xlarge`) are a
> different instance type and are not part of this limit. To raise it, see
> [GPU vCPU limit: requesting more](#gpu-vcpu-limit-requesting-more).

Then tick **OpenShift Lightspeed** and enable the workshop user interface (leave
GitOps and LiteMaaS unchecked unless you need them):

![Enable OpenShift Lightspeed and workshop user interface](../../images/img-workshop-interface.png)

| Field                          | Value                                                           | Notes                                                                       |
| ------------------------------ | --------------------------------------------------------------- | --------------------------------------------------------------------------- |
| OpenShift Lightspeed           | **checked**                                                     | Installs the OpenShift Lightspeed AI assistant in the web console.          |
| Enable workshop user interface | on                                                              | Turns on the RHDP workshop UI for participants.                             |
| Registration                   | `open`                                                          | Leave as open so participants can self-register.                            |

Set the worker count here, when you order. That is simpler than adding nodes
later. If you ordered fewer workers than the [sizing table](#sizing-how-many-worker-nodes)
recommends, use the optional step 2 to add more.

When the environment is ready, run the workshop prep scripts below, in order.

## Run order

Run the scripts in this order, from this folder (`cd scripts/workshop-prep`).
Step 2 is optional, and step 8 is only needed when you run the AI Safety
workshop. Steps 4 and 5 live one folder up (`scripts/`), and step 6 lives in
`scripts/add-on-scripts/`.

| Step | Script | What it does | Arguments to set | Time |
| ---- | ------ | ------------ | ---------------- | ---- |
| 0 | [`install-rhoai-operator.sh`](install-rhoai-operator.sh) | Installs the RHOAI operator pinned to one version (upgrades wait for manual approval) and creates `default-dsc` | Press Enter for 3.5.2 (tested), or set `RHOAI_VERSION` | 2–5 min |
| 1 | [`setup_workshop_users_rbac.sh`](setup_workshop_users_rbac.sh) | Grants each Keycloak user `cluster-admin` and adds them to `rhods-admins` | None | Seconds |
| 2 *(optional)* | [`spin-up-workernodes.sh`](spin-up-workernodes.sh) | Adds worker nodes. Only needed if you ordered fewer workers than the [sizing table](#sizing-how-many-worker-nodes) recommends. | `--users <n>`; preview first with `--dry-run` | 5–15 min |
| 3 | [`gpu_machineset_hardwareprofiles.sh`](gpu_machineset_hardwareprofiles.sh) | Creates a GPU MachineSet (0 nodes) and the `gpu-profile` HardwareProfile that participants select to deploy models on a GPU | None. Then scale the GPU MachineSet up (see [step 3](#step-3-gpu_machineset_hardwareprofilessh)) | 1 min, plus 15–20 min per GPU node |
| 4 | [`../field-source-enable-all-features-35.sh`](../field-source-enable-all-features-35.sh) | Installs the supporting operators (including NFD and the GPU Operator), enables the DSC components, and deploys MLflow and the shared EvalHub | None | 20–40 min on a fresh cluster |
| 5 | [`../field-source-setup-maas-35.sh`](../field-source-setup-maas-35.sh) | Sets up Models-as-a-Service: PostgreSQL, Authorino TLS, and rate limiting | Optional: `--postgres-connection <url>`, `--skip-rate-limiting` | A few minutes |
| 6 | [`../add-on-scripts/deploy-oc-mcp-server.sh`](../add-on-scripts/deploy-oc-mcp-server.sh) | Deploys one shared, read-only OpenShift MCP server (`openshift-mcp-readonly` in `mcp-shared`) and registers it in Gen AI Studio, so participants can select it in the Playground | None | About 1 min |
| 7 | [`setup_workbench_by_users.sh`](setup_workbench_by_users.sh) | Creates a project, PVC, and Jupyter Workbench for each user and configures EvalHub tenants | Optional: `WORKSHOP_USERS`, `WORKBENCH_SIZE` | 1–2 min, plus tenant verification |
| 8 | [`setup_ai_safety_by_users.sh`](setup_ai_safety_by_users.sh) | Installs the AI Safety Python packages and the `compulsory-pizza` Jupyter kernel in each user's existing `my-workbench`. Only needed for the AI Safety workshop. | Optional: workshop branch or tag (default `main`), `WORKSHOP_USERS` | Per user, one at a time (test with one user first) |
| 9 | [`deploy-showroom.sh`](deploy-showroom.sh) | Deploys a Showroom lab guide per user, with Workbench, Console, and Dashboard tabs | **Required:** `WORKSHOPS`. Recommended: `SITE_TITLE`, `HOME_INDEX_FILE` | 5–10 min |

Why this order:

- **RHOAI first (step 0).** Every later step needs it: step 3 creates an RHOAI
`HardwareProfile`, and step 4 expects the operator, `default-dsci`, and
`default-dsc` to exist. Step 0 pins RHOAI to the tested version, so a new
release cannot change the environment between your test run and the workshop.
- **Infrastructure before users (steps 2 and 3).** Nodes are the slowest part.
If you use step 2, run it before the Workbenches: Workbench pods start as soon
as they are created, and if the new nodes are not Ready yet, the first
Workbenches crowd the existing workers and stay there.
`spin-up-workernodes.sh` waits until the new nodes are Ready.
- **GPU setup (step 3) early.** A new GPU node takes 15–20 minutes to become
usable (EC2 boot, then the GPU Operator installs the driver). Creating and
scaling it here lets it come up while steps 4 to 9 run. Step 4 installs the GPU
Operator and NFD, which label the node once it joins. The `gpu-profile`
HardwareProfile must exist before participants deploy models.
- **All features (step 4) before MaaS and the Workbenches.** Step 4 enables the
AI gateway and Models-as-a-Service components and installs RHCL, which step 5
requires. It also deploys the shared EvalHub and MLflow, which step 7 needs.
- **MaaS (step 5) right after step 4.** It builds on the gateway and RHCL from
step 4 and does not depend on the Workbenches.
- **OpenShift MCP server (step 6) after step 4.** It enables the MCP Lifecycle
Operator in `default-dsc` if needed, so run it after step 4 has finished
changing the DSC. Like steps 4 and 5 it is cluster-wide and does not depend on
the Workbenches.
- **Workbenches and EvalHub tenants (step 7) after EvalHub exists.** Tenant
RBAC is applied automatically after the Workbench creation loop and requires
the shared EvalHub ServiceAccount and TrustyAI ClusterRoles from step 4. If you
run step 7 before step 4, the Workbenches are created but tenant setup fails;
re-run step 7 after step 4. Workbench pods do not need to be Running yet.
- **AI Safety (step 8) after the Workbenches are running.** It runs a setup
script inside each user's `my-workbench`, so the Workbench must exist and its
pod must be Running. Running it before step 9 means the kernel is ready when
participants open Showroom.
- **Step 9 last.** `deploy-showroom.sh` adds a Workbench tab only when it finds
a Workbench in the user's project.

> Run step 4 from your own terminal, not the Web Terminal. It installs RHCL,
> which briefly disrupts the cluster's ingress. If your terminal might
> disconnect, run it with
> `nohup bash ../field-source-enable-all-features-35.sh > /tmp/field-source.log 2>&1 &`
> and follow it with `tail -f /tmp/field-source.log`.

All scripts are idempotent. Re-run any of them to add users or pick up changes.

To target specific users instead of everyone in Keycloak, export the **same**
list before running steps 7, 8, and 9. If you use step 2, pass the matching count:

```bash
export WORKSHOP_USERS="user1,user2,user3,user4"
bash spin-up-workernodes.sh --users 4
```

## Prerequisites

- A terminal on your own machine (macOS or Linux), with the `oc` CLI installed
- Already logged in to the cluster as a cluster-admin. Check with `oc whoami`
(it should print your admin user) and `oc whoami --show-server` (it should
print this cluster's API URL).
- The environment ordered with **Enable OPEN Environment?** checked (see
[Before you start](#before-you-start-order-the-environment)).
Without it, the vCPU limit for G and VT instance types (GPU nodes) can be
64 vCPU, which limits how many GPU nodes you can add.
- RHOAI **not** installed yet (environment ordered with **OpenShift AI**
unticked). [Step 0](#step-0-install-rhoai-operatorsh) installs it. If RHOAI is
already installed, step 0 reports the version and exits without changing it.
- Workshop users already provisioned in Keycloak (a `KeycloakRealmImport` CR named
`sso` in the `keycloak` namespace). Step 1 requires this. Steps 2, 7, 8, and 9 can
instead take a user count or an explicit list (`--users`, `WORKSHOP_USERS`).
- For GPU nodes (step 3): the NVIDIA GPU Operator and Node Feature Discovery.
The Field Source base environment does not include them; step 4
(`field-source-enable-all-features-35.sh`) installs both. You can create and
scale the GPU MachineSet before step 4; the node is labelled once step 4 finishes.
- `bash`, `curl`, `python3` (step 3), and `sha256sum` or `shasum` (all present
on macOS and most Linux distributions)

## Sizing: how many worker nodes

Use this table to choose **OpenShift Worker count** when you order (see
[Before you start](#before-you-start-order-the-environment)).
The counts are total workers, including the ones that run the RHOAI platform.

| Users | Workbenches reserve | Workers to order | If already running, add with |
| ----- | ------------------- | ---------------- | ---------------------------- |
| 10 | 10 CPU, 40 GiB | **3** | `bash spin-up-workernodes.sh --users 10` |
| 20 | 20 CPU, 80 GiB | **4** | `bash spin-up-workernodes.sh --users 20` |
| 30 | 30 CPU, 120 GiB | **6** | `bash spin-up-workernodes.sh --users 30` |

Each `m5a.4xlarge` costs about $0.69/hour on demand in us-east.

> **5 workers for 30 users** (the order-form example) fits about 28 users by this
> estimate. That is usually fine, but it leaves little headroom. Order 6, or
> run `bash spin-up-workernodes.sh --users 30` after provisioning to add one more.

How the numbers are worked out:

```
total workers = 1 (platform) + ceil(users / 7)
```

- **Per user**, plan for about 2 CPU and 8 GiB requested: the Small Workbench
(1 CPU / 4 GiB), the Showroom (about 0.1 CPU / 0.25 GiB), and headroom for
what the labs deploy (agents, EvalHub jobs).
- **One** `m5a.4xlarge` has about 15.5 CPU and 58 GiB usable, which fits about
**7 users**.
- **One worker's worth** is reserved for the platform pods that already run on
the base workers (operators, MLflow, EvalHub, monitoring, Dev Spaces).

Adjust when your workshop differs:

| Situation | What to do |
| --------- | ---------- |
| Other user counts | `--users <n>` applies the same formula (for example, 15 users gives 4 workers) |
| Workers already more than 50% reserved before step 7 (`spin-up-workernodes.sh --dry-run` prints this) | Add one more: `--workers <recommended + 1>` |
| `WORKBENCH_SIZE=Medium` (2 CPU / 8 GiB per Workbench) | `USERS_PER_WORKER=4 bash spin-up-workernodes.sh --users <n>` |
| You want an exact node count | `--workers <n>` (total workers, not extra) |

These counts are for CPU workers only. GPU nodes for model serving are added
separately in [step 3](#step-3-gpu_machineset_hardwareprofilessh).

## GPU vCPU limit: requesting more

GPU nodes count against the AWS quota **Running On-Demand G and VT instances**,
measured in vCPU. As noted in [Before you start](#before-you-start-order-the-environment), it can be
as low as **64 vCPU**, which is at most 8 `g6.2xlarge` GPU nodes (8 vCPU each).

| GPU nodes you plan | vCPU needed | Action |
| ------------------ | ----------- | ------ |
| Up to 8 | Up to 64 | Usually fine. Check the current limit first. |
| More than 8 | More than 64 | Request a quota increase from AWS, at least half a day before the workshop |

[`request-more-vcpu.md`](request-more-vcpu.md) walks through raising the limit:
finding the cluster's region, signing in to the AWS console with the RHDP
credentials, submitting the Service Quotas request, following the AWS Support
case, and how long the new limit takes to be provisioned before you scale the
GPU MachineSet.

---

## Step 0: `install-rhoai-operator.sh`

Installs the RHOAI operator, pinned to one version.

```bash
bash install-rhoai-operator.sh
```

It asks which version to install. Press Enter to use **3.5.2**, the version
these scripts are tested on, or type another version to override. To skip the
prompt, set the version up front: `RHOAI_VERSION=3.5.2 bash install-rhoai-operator.sh`.

It:

1. Checks whether RHOAI is already installed. If it is, it reports the version

   and exits without reinstalling or upgrading it (see below)
2. Checks that the version is available in the `stable-3.5` channel
3. Creates the `redhat-ods-operator` namespace, OperatorGroup, and a

   Subscription with **Manual** approval, starting at that version
4. Approves only the InstallPlan for that version
5. Waits for the operator to finish installing
6. Waits for `default-dsci` (created by the operator) and creates

   `default-dsc` from the operator's own default for that version
7. Prints a verification list, including any newer version waiting for approval

Newer releases (for example 3.5.4) show up as a pending InstallPlan that is
**not** approved. That is expected; do not approve it during a workshop.

`default-dsc` is not Ready at the end of this step. That is expected: some
components wait for operators that step 4 installs.

It is idempotent. On a re-run, or on a cluster where RHOAI is already
installed, it changes nothing, except that it creates `default-dsc` if the
operator is installed but no DataScienceCluster exists (for example, after an
interrupted run). It never modifies an existing DataScienceCluster.

| Variable | Default | Description |
| -------- | ------- | ----------- |
| `RHOAI_VERSION` | prompt, default `3.5.2` | Version to install, in the form `X.Y.Z` |
| `RHOAI_CHANNEL` | `stable-<major>.<minor>` (for example `stable-3.5`) | OLM channel |

---

## Step 1: `setup_workshop_users_rbac.sh`

Gives every workshop user the permissions they need for the labs.

```bash
bash setup_workshop_users_rbac.sh
```

It:

1. Reads the users from the `KeycloakRealmImport` CR `sso` in the `keycloak` namespace
2. Creates a `cluster-admin-<username>` ClusterRoleBinding for each user
3. Adds each user to the `rhods-admins` group (creating the group if needed),

   which gives them admin access in the RHOAI dashboard

This script has no options. It always applies to **every** user in the
KeycloakRealmImport, including `admin`, and ignores `WORKSHOP_USERS`. If Keycloak
is not available, it exits with an error.

> **Note:** `field-source-setup-maas-35.sh` does not add users to `rhods-admins`.
> It relies on this script for that.

---

## Step 2 (optional): `spin-up-workernodes.sh`

Skip this step if you ordered the worker count from the
[sizing table](#sizing-how-many-worker-nodes). Use it when the cluster has too
few workers, for example after adding users. Run with `--dry-run` first: it
shows the current workers and how busy they are, without changing anything.

Adds worker nodes by scaling the cluster's **existing** worker MachineSets. Each
new node goes to the MachineSet with the fewest replicas, so nodes spread across
availability zones. GPU MachineSets are skipped.

```bash
bash spin-up-workernodes.sh --users 30 --dry-run   # show the plan only
bash spin-up-workernodes.sh --users 30             # scale and wait for Ready
```

It:

1. Lists the worker MachineSets and their current replica counts
2. Works out the target from `--users` (or the Keycloak user count) or `--workers`
3. Prints how much CPU and memory the current workers already have reserved
4. Scales MachineSets up to the target. It never scales down.
5. Waits up to 15 minutes for the new nodes to be Ready, then prints the

   commands to scale back after the workshop

The script counts the workers you already have. For example, with 5 workers
already running, `--users 30` adds 1 (target 6). With 6 or more, it makes no change.

### Options

| Argument / variable | Default                             | Description                                    |
| ------------------- | ----------------------------------- | ---------------------------------------------- |
| `--users <n>`       | Keycloak user count (minus `admin`) | Number of participants to size for             |
| `--workers <n>`     | *(from* `--users`*)*                | Exact total worker count; overrides `--users`  |
| `--dry-run`         | off                                 | Show the plan without scaling                  |
| `--no-wait`         | off                                 | Scale and exit without waiting for nodes       |
| `USERS_PER_WORKER`  | `7`                                 | Users per added worker node                    |
| `PLATFORM_WORKERS`  | `1`                                 | Workers' worth reserved for the RHOAI platform |
| `WAIT_TIMEOUT`      | `900`                               | Seconds to wait for nodes to be Ready          |

If nodes are not Ready after 15 minutes, check `oc get machines -n openshift-machine-api`
for `Failed` machines. The usual cause is an AWS capacity or quota limit for
`m5a.4xlarge` in that zone.

---

## Step 3: `gpu_machineset_hardwareprofiles.sh`

Sets up GPU capacity for the model-serving labs. Run it once; it takes no
arguments.

```bash
bash gpu_machineset_hardwareprofiles.sh
```

It:

1. Creates a GPU MachineSet named `<infra-id>-worker-gpu-<az>` with **0 nodes**.

   Each node is a `g6.2xlarge` (1 NVIDIA L4 GPU with 24 GB, 8 vCPU, 32 GiB),
    in the same zone and subnet as an existing worker. GPU nodes are tainted
    (`nvidia.com/gpu=True:NoSchedule`), so only GPU workloads run on them.
2. Creates the `gpu-profile (L4)` HardwareProfile in `redhat-ods-applications`,

   or fixes it if it already exists. Participants select it when deploying a
    model. It allows 1–8 CPU, 1–16 GiB memory, and 1–4 GPUs, and targets nodes
    labelled `nvidia.com/gpu.present=true` with the matching toleration.

The script does not start any GPU nodes. Scale the MachineSet up yourself:

```bash
oc get machinesets -n openshift-machine-api | grep gpu        # find the name
oc scale machineset <infra-id>-worker-gpu-<az> -n openshift-machine-api --replicas=<n>
oc get machines -n openshift-machine-api -w                    # wait for Running
oc get nodes -l nvidia.com/gpu.present=true                    # GPU usable when listed
```

How many GPU nodes: one per model that runs at the same time. One L4 fits one
small LLM (about 7–8B parameters). Each `g6.2xlarge` costs about $0.98/hour on
demand in us-east.

> **G/VT vCPU limit:** each `g6.2xlarge` GPU node adds 8 vCPU to the G and VT
> instance limit. Without the OPEN environment, that limit can be as low as
> 64 vCPU, so you might need to increase it if you plan to provision more GPU
> nodes (see [requesting more](#gpu-vcpu-limit-requesting-more)). If a GPU
> machine stays in `Provisioning` or `Failed`, check
> `oc describe machine <name> -n openshift-machine-api` for a quota error.

A new node appears in `oc get nodes` after about 5–10 minutes, but is only
usable for GPU workloads once the GPU Operator has installed the driver and
added the `nvidia.com/gpu.present=true` label, usually 15–20 minutes in total.
If the node joins but never gets that label, check that the GPU Operator is
installed (see [Prerequisites](#prerequisites)).

The script is idempotent. `spin-up-workernodes.sh` ignores the GPU MachineSet.

---

## Step 4: `field-source-enable-all-features-35.sh`

Turns on everything the labs use. It lives one folder up, in `scripts/`.
It needs the RHOAI operator, `default-dsci`, and `default-dsc` from step 0.

```bash
bash ../field-source-enable-all-features-35.sh
```

It:

1. Installs the supporting operators: NFD, NVIDIA GPU Operator, cert-manager,

   LeaderWorkerSet, OpenTelemetry, Tempo, Cluster Observability, and Dev Spaces
2. Patches the `default-dsci` DSCInitialization and the `default-dsc`

   DataScienceCluster to enable the components the labs use (Kueue and
    Trainer stay off)
3. Deploys MLflow, a demo project, and the shared EvalHub. It waits for the

   EvalHub CRD, applies the `evalhub-allow-tenant-jobs` NetworkPolicy that lets
    participant evaluation jobs report status, and refreshes EvalHub's MLflow
    probe if EvalHub started before MLflow
4. Creates the MaaS Gateway, the dashboard menu, and accelerator rules
5. Installs RHCL (Kuadrant and Authorino). This briefly disrupts ingress, so it

   runs after everything else is configured
6. Restarts the dashboard and prints a verification list. Items marked `[!!]`

   are not ready yet

It is idempotent. If a step times out or the terminal disconnects, re-run it;
operators keep installing in the background. To skip operator installation on
a re-run, use `--skip-install`.

---

## Step 5: `field-source-setup-maas-35.sh`

Sets up Models-as-a-Service on top of the gateway and RHCL from step 4. It
lives one folder up, in `scripts/`.

```bash
bash ../field-source-setup-maas-35.sh
```

It deploys a POC PostgreSQL for MaaS, configures Authorino TLS through the
OpenShift service CA, and sets up Redis rate limiting. Participants then
deploy models and create subscriptions from the dashboard.

It does not add users to `rhods-admins`; step 1 does that.

---

## Step 6: `deploy-oc-mcp-server.sh`

Deploys **one shared, read-only OpenShift MCP server** for the whole cluster and
registers it in Gen AI Studio. Participants select it in the **Gen AI studio →
Playground** to ask the model about live cluster state. It lives in
`scripts/add-on-scripts/`.

```bash
bash ../add-on-scripts/deploy-oc-mcp-server.sh
```

It takes about 1 minute and ends with `All checks passed`. It creates:

| Item | Name |
| ---- | ---- |
| MCP Lifecycle Operator | DSC component `mcplifecycleoperator` set to `Managed` (only if it isn't already) |
| Project | `mcp-shared` |
| ServiceAccount + RBAC | `mcp-cluster-viewer`, bound to the cluster `view` role |
| MCP server | MCPServer `openshift-mcp-readonly` (read-only, no write tools, no Secrets) |
| Gen AI Studio entry | Key `OpenShift-MCP-Cluster-Read-Only` in ConfigMap `gen-ai-aa-mcp-servers` (`redhat-ods-applications`) |

Check it in the dashboard: **Gen AI studio → AI asset endpoints → MCP servers**
shows `OpenShift-MCP-Cluster-Read-Only` as healthy.

> **The endpoint has no authentication inside the cluster.** Anyone who can select
> it in the Playground can read pods, logs, events, and resources in every
> namespace (never Secrets). Use it on workshop and demo clusters only.

> **The model must support tool calling.** Participants who use the MCP server in
> the Playground need a model deployed with `--enable-auto-tool-choice` and a
> matching `--tool-call-parser` (for Gemma 4: `--tool-call-parser=gemma4`).

The script is safe to re-run. If a name it uses already exists and wasn't created
by it, it stops before changing anything. For options, name clashes, and removal,
see the [add-on scripts README](../add-on-scripts/README.md#cluster-wide-openshift-mcp-server-deploy-oc-mcp-serversh).

---

## Step 7: `setup_workbench_by_users.sh`

Creates one OpenShift AI Workbench per participant, using the
**Jupyter | Data Science | CPU | Python 3.12** image.

To create Workbenches for every Keycloak user (admin is skipped):

```bash
bash setup_workbench_by_users.sh
```

To create Workbenches only for specific users:

```bash
WORKSHOP_USERS="user1,user2,user3,user4" bash setup_workbench_by_users.sh
```

For each user it:

1. Creates the OpenShift AI project `<username>` (visible in the dashboard)
2. Grants the user `admin` on that project
3. Creates a `20Gi` PVC for notebook storage
4. Creates a `Notebook` CR named `my-workbench`, using `inject-auth` on

   Gateway-based clusters and `inject-oauth` on legacy clusters
5. Prints each Workbench URL

Existing Workbenches are left unchanged. To change the size or image of an
existing one, delete it (`oc delete notebook my-workbench -n <user>`) and re-run.

### EvalHub tenant setup

Deploy EvalHub and MLflow first using `field-source-enable-all-features-35.sh` ([step 4](#step-4-field-source-enable-all-features-35sh)).
The regular `bash setup_workbench_by_users.sh` command configures EvalHub tenants
automatically after the Workbench creation loop and before URL lookup.
It uses only users whose project, PVC, and Notebook were provisioned successfully,
including existing Workbenches. It never discovers users a second time, so the
Workbench selection and `SKIP_ADMIN` discovery filter are preserved. If no users
were provisioned successfully, tenant setup is skipped and the command fails.

For each selected project it applies seven RoleBindings, two Roles, a job
ServiceAccount, and the dedicated `evalhub-service-ca` ConfigMap. The central
EvalHub ServiceAccount receives access to all Secrets in the project, including
create, update, patch, and delete; the job ServiceAccount receives namespace
`edit` access, MLflow access, and `status-events/create` permission to report
progress and completion. Notebook and PVC specifications, MLflow workspace
configuration, and artifact storage settings are not changed by the tenant stage.

Before applying tenant resources, it checks the shared EvalHub ServiceAccount and
all four required TrustyAI ClusterRoles. It then verifies both ServiceAccounts'
permissions, including MLflow and status-event authorization through SubjectAccessReviews, and
waits up to 10 seconds per project for the service CA bundle. An empty CA bundle
is a failure. This verifies RBAC and CA injection; run the lab's setup notebook to
confirm EvalHub and MLflow work end to end.

If EvalHub cached a failed MLflow workspace probe at startup, the script waits for
MLflow, checks its server-info API, and replaces the EvalHub API Pod once to refresh
the probe. Direct Pod replacement avoids the Operator reverting Deployment restart
annotations.
Healthy EvalHub instances are left running. The default EvalHub SQLite database
is in memory, so re-register custom providers in the setup notebook after this
recovery restart. Tenant failures do not trigger a restart.

Tenant setup runs in a separate subshell, with no helper file or download needed,
so the regular `curl | bash` command also configures EvalHub tenants. On any
Workbench or tenant error, the script prints the available Workbench URLs and summary before
returning a nonzero exit status. Tenant failures are reported separately from
Workbench creation failures. Resources already applied are retained; correct the
error and rerun the same command. Set `ENABLE_EVALHUB_TENANTS=false` only when
intentionally skipping tenant setup; then no EvalHub resources are read or applied.

### Options

| Variable | Default | Description |
| -------- | ------- | ----------- |
| `WORKSHOP_USERS` | *(auto)* | Comma-separated users; if unset, discovered from Keycloak |
| `SKIP_ADMIN` | `admin` | Comma-separated usernames to skip during discovery |
| `KC_NAMESPACE` | `keycloak` | Keycloak namespace |
| `KC_REALM_IMPORT_NAME` | `sso` | `KeycloakRealmImport` CR name |
| `WORKBENCH_NAME` | `my-workbench` | Notebook name |
| `WORKBENCH_SIZE` | `Small` | `Tiny` / `Small` / `Medium` / `Large` (affects [sizing](#sizing-how-many-worker-nodes)) |
| `PVC_SIZE` | `20Gi` | Workbench storage size |
| `STORAGE_CLASS` | *(cluster default)* | PVC StorageClass override |
| `IMAGE_STREAM` | *(auto)* | ImageStream name in `redhat-ods-applications` |
| `IMAGE_TAG` | *(auto)* | ImageStream tag |
| `ENABLE_EVALHUB_TENANTS` | `true` | Configures and verifies EvalHub tenants after Workbench provisioning; set to `false` to skip |
| `EVALHUB_NS` | `redhat-ods-applications` | Shared EvalHub namespace, used only when tenant setup is enabled |

### Check the result

A printed URL does not mean the Workbench is running. Before the workshop, check:

```bash
oc get notebooks -A
oc get pods -A -l notebook-name=my-workbench    # all should be Running, none Pending
```

Workbench URLs look like this:

```
# Gateway-based clusters
https://<data-science-gateway-host>/notebook/<username>/my-workbench/

# Legacy clusters (per-workbench Route)
https://my-workbench-<username>.<cluster-domain>/notebook/<username>/my-workbench/
```

If the script warns that an existing Workbench is missing `inject-auth`, that
Workbench was created before the cluster moved to the AI Gateway. Follow the
[OpenShift AI authentication migration procedure](https://docs.redhat.com/en/documentation/red_hat_openshift_ai_self-managed/3.5/html/upgrading_openshift_ai_self-managed/post-upgrade-steps-for-openshift-ai_upgrade),
or delete and re-create the Workbench.

---

## Step 8: `setup_ai_safety_by_users.sh`

Only needed when your `WORKSHOPS` list includes the AI Safety workshop. Skip it
otherwise.

Prepares the Python dependencies and Jupyter kernel for the
[AI Safety workshop](https://github.com/hyogrin/rhoai-ai-safety-workshop) in each
participant's existing `my-workbench` from step 7. It does not create cluster
resources. For each user it waits for the Workbench to be rolled out, then runs
the workshop's `scripts/setup-workbench.sh --prepare-environment` inside it,
which:

1. Installs `uv` into `/opt/app-root/src/.ai-safety-workbench/bin`
2. Installs the workshop's locked dependencies into
   `/opt/app-root/src/.ai-safety-workbench/.venv`
3. Registers the Jupyter kernel **Python 3.12 (compulsory pizza)**
   (`compulsory-pizza`)

Everything is stored on the Workbench PVC, so it survives pod restarts. The
Workbench pods need internet access to download from GitHub, astral.sh, and
pypi.org.

Users are processed one at a time. Try one user first to check that it works and
to see how long one user takes:

```bash
WORKSHOP_USERS=user1 bash setup_ai_safety_by_users.sh main
```

Then run it for every Keycloak user (admin is skipped):

```bash
bash setup_ai_safety_by_users.sh main
```

The argument is the workshop branch or tag to install from (default `main`).
Use the same ref in the `ai-safety` line of `WORKSHOPS` in
[step 9](#step-9-deploy-showroomsh). When releasing a branch or tag other than
`main`, also set `workshop-ref` in the workshop's `content/antora.yml` to the
same ref.

The script is safe to re-run: users who are already prepared are checked and
skipped quickly. If some users fail, fix the error it prints and run it again.

Participants still run Setup in the Web Terminal during the workshop. That
clones the exercises into their Workbench, deploys the demo, and configures
model access with their accounts.

### Options

| Argument / variable | Default | Description |
| ------------------- | ------- | ----------- |
| first argument | `main` | Branch or tag of `hyogrin/rhoai-ai-safety-workshop` |
| `WORKSHOP_USERS` | *(auto)* | Comma-separated users; if unset, discovered from Keycloak |
| `SKIP_ADMIN` | `admin` | Comma-separated usernames to skip during discovery |
| `KC_NAMESPACE` | `keycloak` | Keycloak namespace |
| `KC_REALM_IMPORT_NAME` | `sso` | `KeycloakRealmImport` CR name |

The script always uses the Workbench name `my-workbench`. It does not read
`WORKBENCH_NAME` from step 7.

### Check the result

```bash
oc -n user1 exec statefulset/my-workbench -c my-workbench -- \
  bash -c 'ls /opt/app-root/src/.ai-safety-workbench/.venv/bin/python && jupyter kernelspec list'
```

The output should show the Python path and `compulsory-pizza`. In the
Workbench UI, the Launcher shows a **Python 3.12 (compulsory pizza)** tile.

---

## Step 9: `deploy-showroom.sh`

Deploys one Showroom lab guide per participant into the same `<username>`
project as their Workbench. Each Showroom is personalized with the user's
username, password, and login command, and shows the Workbench, OpenShift Console,
and RHOAI Dashboard as tabs next to the lab content.

No Helm or image build is needed. The Showrooms run from ConfigMaps and the
upstream `quay.io/rhpds` images. After deployment, a small UBI Nginx server hosts
a shared HTML page with links to every participant's Showroom. The cluster
needs internet access to pull images, download lab content from Git, and fetch
the Showroom theme from GitHub.

```bash
export SITE_TITLE="RHOAI Hands-on Workshop"
export HOME_INDEX_FILE="$PWD/my-home.adoc"
export WORKSHOPS="
basic-inference|https://github.com/jingggg-wenn/rhoai-basic-inference-workshop|main|content|Basic Inference
agentops|https://github.com/hyogrin/rhoai-basic-agentops-workshop|main|content|AgentOps Workshop
evalhub|https://github.com/hyogrin/rhoai-basic-evalhub-workshop|main|content|Eval Hub Workshop
ai-safety|https://github.com/hyogrin/rhoai-ai-safety-workshop.git|main|content|AI Safety Workshop
"
ai_safety_demo_tab=
if grep -qE '^[[:space:]]*ai-safety[[:space:]]*[|]' <<< "$WORKSHOPS"; then
  workshop_ingress_domain=$(oc get ingress.config.openshift.io cluster -o jsonpath='{.spec.domain}')
  ai_safety_demo_tab="SW Sandbox Demo|https://demo-app-{user}.${workshop_ingress_domain}/|false"
fi
EXTRA_TABS="$ai_safety_demo_tab" bash deploy-showroom.sh
```

Run this from `scripts/workshop-prep`, so `$PWD/my-home.adoc` points to the
sample home page in this folder. Showroom opens that home page and lists the
configured workshops in its navigation.

If Keycloak is not available, also set `WORKSHOP_USERS` and `USER_PASSWORD`.
When `USER_PASSWORD` is unset, each user's own password is read from their
Keycloak entry.

### SW Sandbox Demo tab

The step 9 examples add the *SW Sandbox Demo* tab only when `WORKSHOPS` includes
`ai-safety`. Showroom replaces `{user}` in `EXTRA_TABS` with the participant's
OpenShift username, so the link matches the `demo-app-<username>.<ingress-domain>`
Route that AI Safety Setup creates. The `false` setting embeds the demo in an
iframe inside Showroom.

The link can appear before the participant has deployed the app. Participants
wait for *Setup complete* in Web Terminal, then open *SW Sandbox Demo* in Showroom.
As soon as the Route is ready, the link works from the existing Showroom.
Showroom reads its tab configuration at startup, so adding a tab during
participant Setup would require a Showroom rollout for each participant.

### `WORKSHOPS` format

One workshop per line, pipe-delimited: `name|git_url|git_ref|content_path[|title]`

| Field | Required | Description |
| ----- | -------- | ----------- |
| `name` | yes | URL path and Antora component name (`a-z0-9` and hyphens) |
| `git_url` | yes | HTTPS Git URL (no credentials) |
| `git_ref` | yes | Branch or tag (commit SHAs are not supported) |
| `content_path` | yes | Directory containing `antora.yml` (for example `content`) |
| `title` | no | Name shown on the home page (defaults to `name`) |

Blank lines and lines starting with `#` are ignored.

### Options

| Variable | Default | Description |
| -------- | ------- | ----------- |
| `WORKSHOPS` | *(none)* | Workshop list (see format above). Required. |
| `SITE_TITLE` | `Workshop` | Title shown in the browser tab and on the home page |
| `WORKSHOP_USERS` | *(auto)* | Comma-separated users; if unset, discovered from Keycloak (`admin` skipped) |
| `USER_PASSWORD` | *(auto)* | One password for all users; otherwise each user's Keycloak password |
| `HOME_INDEX_FILE` | *(auto-generated)* | Custom home page `.adoc`, local path or `https://` URL. Used only with 2+ workshops. |
| `KC_NAMESPACE` | `keycloak` | Keycloak namespace |
| `KC_REALM_IMPORT_NAME` | `sso` | `KeycloakRealmImport` CR name |
| `MAX_PARALLEL` | `10` | Maximum rollouts waited on at once |
| `EXTRA_TABS` | *(none)* | Extra tabs, one per line: `name\|url\|external`. Use `{user}` in a URL for the participant username. |
| `SKIP_FRAME_PATCH` | *(off)* | Set to `true` to skip the ingress header changes for embedding |
| `LINKS_NAMESPACE` | `showroom-links` | Namespace and hostname prefix for the shared participant links page |

### Custom home page

With more than one workshop, a home page listing them is generated for you. To
use your own, point `HOME_INDEX_FILE` at an AsciiDoc file. The sample
[`my-home.adoc`](my-home.adoc) in this folder is a starting point. Link to each
workshop with `xref:<name>::index.adoc[Title]`, where `<name>` matches the first
field of its `WORKSHOPS` line. With a single workshop there is no home page;
Showroom opens that workshop directly.

### Result

Each user gets a Showroom at:

```
https://showroom-showroom-<username>.<cluster-domain>
```

Share this common URL with participants:

```text
https://showroom-links.<cluster-domain>
```

The HTML page lists usernames with clickable lab instruction links. Participants
select their assigned username. The page is accessible without a login and
contains no passwords or tokens.

After **all** users' Routes are admitted and **all** Showroom rollouts finish
successfully, the script generates `index.html` and stores it in the
`showroom-links` ConfigMap in `LINKS_NAMESPACE`. It applies a Deployment,
Service, and HTTPS Route with the same resource name, then waits for the page
server rollout and Route admission before printing **Share URL**. A custom
`LINKS_NAMESPACE` changes the URL to `https://<LINKS_NAMESPACE>.<cluster-domain>`.

Rerunning updates the same resources and URL. A content checksum triggers a page
server rollout when the HTML or Nginx configuration changes, and the page is
served with `Cache-Control: no-store`. Always run with the **full participant
list**: the page is regenerated from the users selected in that run.

If any user deployment fails, publication is skipped and the existing shared
page is left unchanged. If publishing the page itself fails, the script exits
with a nonzero status and does not report a successful Share URL. Correct the
error and rerun.

This page is hosted on the lab cluster and does not require an RHDP message
template change or userinfo collection. The script no longer creates
`showroom-userinfo` ConfigMaps; any created by older versions are left in place.

To refresh content after a Git change, re-run the script, or restart one user's pod:

```bash
oc rollout restart deployment/showroom -n user1
```

> **Note:** `deploy-showroom.sh` updates the default IngressController response
> headers so the Console and Dashboard can be embedded in Showroom. Only the
> Showroom origins from the current run are allowed, so always run it with the
> full participant list.

---

## Running without cloning the repo

None of the scripts need local files, so you can also run them straight from
GitHub with `curl | bash`. Run this in your own terminal, logged in to the
cluster, as above. Pass script arguments after `bash -s --`:

```bash
SCRIPTS=https://raw.githubusercontent.com/jingggg-wenn/rhoai-field-source-setup-guide/refs/heads/main/scripts
BASE=$SCRIPTS/workshop-prep

# Step 0 (RHOAI_VERSION skips the prompt)
curl -sL "$BASE/install-rhoai-operator.sh" | RHOAI_VERSION=3.5.2 bash

# Step 1
curl -sL "$BASE/setup_workshop_users_rbac.sh" | bash

# Step 2 (optional)
curl -sL "$BASE/spin-up-workernodes.sh" | bash -s -- --users 30

# Step 3 (then scale the GPU MachineSet, see step 3 above)
curl -sL "$BASE/gpu_machineset_hardwareprofiles.sh" | bash

# Step 4
curl -sL "$SCRIPTS/field-source-enable-all-features-35.sh" | bash

# Step 5
curl -sL "$SCRIPTS/field-source-setup-maas-35.sh" | bash

# Step 6
curl -sL "$SCRIPTS/add-on-scripts/deploy-oc-mcp-server.sh" | bash

# Step 7
curl -sL "$BASE/setup_workbench_by_users.sh" | bash

# Step 8 (AI Safety workshop only; the argument is the workshop branch or tag)
curl -sL "$BASE/setup_ai_safety_by_users.sh" | bash -s -- main

# Step 9
export SITE_TITLE="RHOAI Hands-on Workshop"
export HOME_INDEX_FILE="$BASE/my-home.adoc"
export WORKSHOPS="
basic-inference|https://github.com/jingggg-wenn/rhoai-basic-inference-workshop|main|content|Basic Inference
agentops|https://github.com/hyogrin/rhoai-basic-agentops-workshop|main|content|AgentOps Workshop
evalhub|https://github.com/hyogrin/rhoai-basic-evalhub-workshop|main|content|Eval Hub Workshop
ai-safety|https://github.com/hyogrin/rhoai-ai-safety-workshop.git|main|content|AI Safety Workshop
"
ai_safety_demo_tab=
if grep -qE '^[[:space:]]*ai-safety[[:space:]]*[|]' <<< "$WORKSHOPS"; then
  workshop_ingress_domain=$(oc get ingress.config.openshift.io cluster -o jsonpath='{.spec.domain}')
  ai_safety_demo_tab="SW Sandbox Demo|https://demo-app-{user}.${workshop_ingress_domain}/|false"
fi
curl -sL "$BASE/deploy-showroom.sh" | EXTRA_TABS="$ai_safety_demo_tab" bash
```

## Cleanup after the workshop

**If you used step 2 and are keeping the environment**, scale the workers back
to stop the extra EC2 charges. `spin-up-workernodes.sh` prints the exact
`oc scale machineset ...` commands, with the original replica counts, at the end
of its run. Do this after removing the Workbenches and Showrooms, so their pods
are not moved onto the remaining nodes. If you are deleting the whole RHDP
environment, skip this.

**Scale GPU nodes to 0** if you are keeping the environment. GPU nodes are the
most expensive part of the cluster:

```bash
oc scale machineset <infra-id>-worker-gpu-<az> -n openshift-machine-api --replicas=0
```

**Remove only the Showroom resources.** This keeps each user's project,
Workbench, and storage:

```bash
for ns in user1 user2 user3 user4; do
  oc delete deployment/showroom service/showroom route/showroom configmap/showroom-config configmap/showroom-userinfo \
    -n "$ns" --ignore-not-found
done
```

Remove the shared links page (use your custom `LINKS_NAMESPACE` if set):

```bash
oc delete deployment/showroom-links service/showroom-links route/showroom-links configmap/showroom-links \
  -n "${LINKS_NAMESPACE:-showroom-links}" --ignore-not-found
```

To remove everything for a user, including their Workbench data, delete the
project: `oc delete project user1`.

**Remove the shared OpenShift MCP server from step 6.** This removes only what
the script created (its Gen AI Studio key, ClusterRoleBinding, and the
`mcp-shared` project):

```bash
bash ../add-on-scripts/deploy-oc-mcp-server.sh --delete
```

**Remove the permissions granted in step 1:**

```bash
for u in user1 user2 user3 user4; do
  oc delete clusterrolebinding "cluster-admin-$u" --ignore-not-found
  oc adm groups remove-users rhods-admins "$u"
done
```
