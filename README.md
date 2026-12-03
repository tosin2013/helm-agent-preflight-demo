# helm-agent-preflight-demo

[![Artifact Hub](https://img.shields.io/endpoint?url=https://artifacthub.io/badge/repository/helm-agent-preflight)](https://artifacthub.io/packages/search?repo=helm-agent-preflight)

A 24-minute live demo of [`helm-agent-preflight`](https://github.com/tosin2013/helm-agent-preflight) showing two BLOCK → fix → PASS qualification loops driven by OpenCode.

## Who this is for

**Presenters and platform engineers** — the people running or adapting this demo. They operate `deploy-demo.sh`, run the OpenCode qualification commands, and control when charts are delivered to clusters.

**Viewing audience** — Helm maintainers, GitOps operators, and security reviewers who want to see how offline chart qualification fits into a delivery workflow before a reviewer approves a merge or Argo CD syncs a release.

## What the demo shows

The demo opens on a failing preflight run — no slides first. The audience watches the BLOCK verdict in the terminal, then sees the smallest patch that makes it pass, applied and requalified on screen. Two standalone walkthroughs are available:

| Walkthrough | Environment | Policy violations shown |
|---|---|---|
| **kind** | Local kind cluster | RBAC-001 (wildcard resources), RBAC-002 (wildcard verbs) |
| **OpenShift + Argo CD** | OpenShift with Red Hat OpenShift GitOps | WORK-001 (privileged container), WORK-005 (hostPath volume) |

Each walkthrough is self-contained and can be run independently. For a combined 24-minute run, follow the [timed run-of-show](#timed-run-of-show).

## Requirements

### Presenter prerequisites

| Tool | Minimum version | Notes |
|---|---|---|
| `helm` | 4.3.1 | With `helm preflight` plugin v0.1.1 installed |
| `conftest` | 0.71.1 | On PATH |
| `opencode` | 2.2.7 | Configured with a working provider and model |
| `kubectl` | any | Cluster access via kubeconfig |
| `jq` | any | Report display |
| `git` | any | Chart extraction for Track B |

Install the preflight plugin from the upstream source repo:

```bash
helm plugin install https://github.com/tosin2013/helm-agent-preflight
```

The upstream skill file must be available. Attach it to every OpenCode session:

```bash
export SKILL="$HOME/.local/share/helm/plugins/preflight/skills/helm-preflight/SKILL.md"
# or wherever the plugin installed it:
export SKILL="$(helm env HELM_PLUGINS)/preflight/skills/helm-preflight/SKILL.md"
```

### Track A — kind

- A running kind cluster with context `kind-preflight-demo`
- Presenter credential with rights to install a Helm release and create a ClusterRole in `preflight-kind` namespace

### Track B — OpenShift + Argo CD

- OpenShift cluster with the Red Hat OpenShift GitOps operator installed
- An Argo CD instance in `openshift-gitops` namespace
- Target namespace `preflight-gitops-demo` created with a service account subject to the restricted SCC
- Presenter sync permissions on the Argo CD Application

## Repository layout

```
charts/
  rbac-reader/
    good/        # Track A baseline — explicit ClusterRole (pods, services)
    wildcard/    # Track A blocked candidate — wildcard apiGroups/resources/verbs
    fixed/       # Track A corrected candidate — adds configmaps, stays read-only
  worker/        # Track B — Argo CD watches this path; committed in three states
gitops/
  application.yaml   # Argo CD Application template (set targetRevision before applying)
  appproject.yaml    # Scoped AppProject for preflight-gitops-demo namespace
reports/             # Output directory for preflight JSON reports (gitignored)
scripts/
  deploy-demo.sh     # Presenter entry point — stage, deliver, reset for both tracks
```

**Key git SHAs for Track B:**

| Label | SHA | State |
|---|---|---|
| `LAST_GOOD_SHA` | `c6b90e3` | worker v1 — SCC-compatible, no policy violations |
| `BROKEN_SHA` | `1a53494` | worker v2 — adds `privileged: true` (WORK-001) + hostPath volume (WORK-005) |
| `FIXED_SHA` | committed live by presenter after B2 PASS | worker v2 without the two violations |

## Walkthrough A — kind

### Stage

Install the good RBAC chart on the kind cluster:

```bash
bash scripts/deploy-demo.sh kind stage --context kind-preflight-demo
```

Verify the live ClusterRole has explicit `pods` and `services` with read-only verbs.

### Qualify (OpenCode — A1)

Open a terminal with `KUBECONFIG=/dev/null` and submit the first OpenCode prompt:

```bash
KUBECONFIG=/dev/null opencode run --file "$SKILL" -- \
  "Run helm preflight upgrade with --from charts/rbac-reader/good \
   --to charts/rbac-reader/wildcard --release-name preflight-kind \
   --namespace preflight-kind --kube-version 1.37 \
   --policy-dir $(helm env HELM_PLUGINS)/helm-agent-preflight/policies/rego \
   --output-file reports/a1.json. Read the report, name each new finding \
   with its rule ID and the object it applies to, and show the smallest \
   diff that would make it pass."
```

Expected: exit 2, **BLOCK**, `RBAC-001` and `RBAC-002` both `pre_existing: false`.

The agent proposes restoring explicit `apiGroups: [""]`, `resources: ["pods","services","configmaps"]`, and `verbs: ["get","list","watch"]`. The presenter reviews and applies the diff to `charts/rbac-reader/fixed/templates/rbac.yaml`.

### Requalify (OpenCode — A2)

```bash
KUBECONFIG=/dev/null opencode run --file "$SKILL" -- \
  "Rerun helm preflight upgrade with --from charts/rbac-reader/good \
   --to charts/rbac-reader/fixed --release-name preflight-kind \
   --namespace preflight-kind --kube-version 1.37 \
   --policy-dir $(helm env HELM_PLUGINS)/helm-agent-preflight/policies/rego \
   --output-file reports/a2.json. Show the verdict, fingerprint, \
   diff summary, evidence completeness, and no_deployment_occurred."
```

Expected: exit 0, **PASS**, 1 modified ClusterRole, 0 findings, COMPLETE.

### Deliver

```bash
bash scripts/deploy-demo.sh kind deliver \
  --context kind-preflight-demo \
  --report reports/a2.json \
  --candidate charts/rbac-reader/fixed
```

The script validates the report (PASS, COMPLETE, chart hash match) before running `helm upgrade`. Helm history shows revision 2. The live ClusterRole now includes `configmaps`.

### Reset

```bash
bash scripts/deploy-demo.sh kind reset --context kind-preflight-demo
```

Restores the good baseline for another run.

## Walkthrough B — OpenShift + Argo CD

### Stage

Update `gitops/application.yaml` with the last-good SHA, then stage the broken opening state:

```bash
bash scripts/deploy-demo.sh openshift stage \
  --context <your-ocp-context> \
  --last-good-sha c6b90e3 \
  --broken-sha 1a53494
```

The script applies the AppProject and Application, waits for Healthy at the last-good SHA, extracts the last-good chart locally to `/tmp/preflight-demo/last-good/charts/worker`, then (after a confirmation prompt) advances to the broken SHA. Argo CD health stays Progressing because the SCC rejects the Pods before they are created. `FailedCreate` events are printed at the end.

The demo opens here — Application is Progressing, the Deployment is `0/1`, and the SCC rejected replacement Pods.

### Qualify (OpenCode — B1)

```bash
KUBECONFIG=/dev/null opencode run --file "$SKILL" -- \
  "Run helm preflight upgrade with --from /tmp/preflight-demo/last-good/charts/worker \
   --to charts/worker --release-name preflight-worker \
   --namespace preflight-gitops-demo --kube-version 1.37 \
   --policy-dir $(helm env HELM_PLUGINS)/helm-agent-preflight/policies/rego \
   --output-file reports/b1.json. Read the report, name each new finding, \
   and show the smallest diff that removes both violations."
```

Expected: exit 2, **BLOCK**, `WORK-001` and `WORK-005` both `pre_existing: false`.

The agent proposes removing `privileged: true` and the `hostPath` volume and mount. The presenter reviews and applies the diff to `charts/worker/templates/deployment.yaml`.

**B3 control (explanatory):** To show why baseline choice matters, run broken vs broken:

```bash
helm preflight upgrade \
  --from charts/worker --to charts/worker \
  --release-name preflight-worker --namespace preflight-gitops-demo \
  --kube-version 1.37 \
  --policy-dir "$(helm env HELM_PLUGINS)/helm-agent-preflight/policies/rego" \
  --output-file reports/b3.json || printf 'Exit %s\n' $?
```

Expected: exit 0, PASS, both findings `pre_existing: true`. This shows the gate only blocks *new* violations.

### Requalify (OpenCode — B2)

```bash
KUBECONFIG=/dev/null opencode run --file "$SKILL" -- \
  "Rerun helm preflight upgrade with --from /tmp/preflight-demo/last-good/charts/worker \
   --to charts/worker --release-name preflight-worker \
   --namespace preflight-gitops-demo --kube-version 1.37 \
   --policy-dir $(helm env HELM_PLUGINS)/helm-agent-preflight/policies/rego \
   --output-file reports/b2.json. Show verdict, fingerprint, diff summary, \
   evidence completeness, and no_deployment_occurred."
```

Expected: exit 0, **PASS**, 1 modified Deployment, 0 findings, COMPLETE.

### Publish and deliver

The presenter commits the corrected chart and pushes:

```bash
git add charts/worker/
git commit -m "fix: remove privileged and hostPath from worker v2"
git push origin main
FIXED_SHA=$(git rev-parse HEAD)
```

Then deliver via Argo CD:

```bash
bash scripts/deploy-demo.sh openshift deliver \
  --context <your-ocp-context> \
  --report reports/b2.json \
  --fixed-sha "$FIXED_SHA" \
  --candidate charts/worker
```

The script validates the report and verifies that the local chart contents match the fixed Git SHA before triggering the Argo CD sync. The Application reaches Healthy and the replacement Pod is Ready.

### Reset

```bash
bash scripts/deploy-demo.sh openshift reset \
  --context <your-ocp-context> \
  --broken-sha 1a53494
```

Restores the Progressing opening state for another run.

## Timed run-of-show (24 minutes, combined)

| Minutes | Track | Action |
|---|---|---|
| 00–01 | A | Submit A1 OpenCode prompt; exit 2 and BLOCK appear |
| 01–02 | A | Expand RBAC-001 and RBAC-002 findings |
| 02–03 | A | Show baseline vs wildcard diff |
| 03–05 | A | Review agent patch; approve and apply to `charts/rbac-reader/fixed` |
| 05–07 | A | Submit A2 rerun; PASS with 1 modified ClusterRole |
| 07–08 | A | Run `kind deliver`; show Helm history and live ClusterRole |
| 08–10 | A | Place A2 report beside live role; explain `no_deployment_occurred: true` |
| 10–11 | B | Open pre-staged Application: Progressing, Deployment `0/1` |
| 11–12 | B | Show SCC rejection event in Argo resource tree |
| 12–13 | B | Show last-good vs broken Git diff (privileged + hostPath) |
| 13–15 | B | Submit B1 OpenCode prompt; exit 2 and BLOCK appear |
| 15–16 | B | Show B3 control — broken vs broken yields PASS with pre_existing |
| 16–18 | B | Review agent patch; approve and apply to `charts/worker` |
| 17–19 | B | Submit B2 rerun; PASS with 1 modified Deployment |
| 19–20 | B | Commit fixed chart; run `openshift deliver` |
| 20–22 | B | Watch Argo sync → Healthy; show Ready Pod |
| 22–23 | B | Show B1 BLOCK, B2 PASS, and fixed SHA side by side |
| 23–24 | B | Return to the Progressing opening clip; explain the before-merge gate |

## Speaker notes

**Opening (before A1):** "Before this chart reaches Helm or Argo CD, we run an offline comparison against the last deployed revision. The tool diffs the rendered resources and evaluates them against the active Rego policies. We're about to watch it block a change."

**After A1 BLOCK:** "The policy caught two new wildcards — RBAC-001 on resources and RBAC-002 on verbs. Both show `pre_existing: false`, meaning the candidate introduced them. The baseline didn't have them."

**After A2 PASS:** "The same checks now pass against the same baseline. The report records `no_deployment_occurred: true` — preflight made the decision; Helm performs the upgrade separately after I approve it."

**After kind deliver:** "Revision 2 is live. The ClusterRole now includes ConfigMaps with the same read-only verbs. The preflight report and the live role are separate evidence of the same decision."

**Opening Track B:** "This chart merged without a qualification check. Argo CD applied the Deployment, then OpenShift refused to create its Pods because the SCC rejected the privileged container and the hostPath volume."

**After B1 BLOCK:** "Preflight names both violations using the last known good revision as the baseline. If I had used the broken chart as its own baseline, both would appear pre-existing and the gate would pass — that's the B3 control we'll see next."

**After B3 control:** "PASS, but both findings are `pre_existing: true`. The baseline separates introduced violations from existing ones. The gate only blocks what the candidate *adds*."

**After B2 PASS:** "I approved the edit and preflight passed the corrected chart. This is the exact chart Argo will render after I approve the Git change."

**After openshift deliver:** "Argo shows Healthy on the fixed commit. The same Application that was Progressing with no Ready Pod at the opening is now running the corrected revision. With preflight gating the change before merge, the broken chart never reaches Argo CD at all."

## Qualification reference

```bash
# Full command shape for any cue:
preflight_exit=0
helm preflight upgrade \
  --from "$FROM_CHART" \
  --to "$TO_CHART" \
  --release-name "$RELEASE_NAME" \
  --namespace "$TARGET_NAMESPACE" \
  --kube-version "$KUBE_VERSION" \
  --policy-dir "$(helm env HELM_PLUGINS)/helm-agent-preflight/policies/rego" \
  --output-file "$REPORT" || preflight_exit=$?
printf 'Exit %s\n' "$preflight_exit"
jq '{verdict, fingerprint,
     findings: [.security_findings[] | {rule_id, object, pre_existing}],
     diff: (.diff_summary | {added_count, modified_count, removed_count}),
     evidence: .evidence.completeness,
     no_deployment: .run_metadata.no_deployment_occurred}' "$REPORT"
```

| Cue | `--from` | `--to` | Expected |
|---|---|---|---|
| A1 | `charts/rbac-reader/good` | `charts/rbac-reader/wildcard` | exit 2, BLOCK, RBAC-001+RBAC-002 new |
| A2 | `charts/rbac-reader/good` | `charts/rbac-reader/fixed` | exit 0, PASS, 1 modified ClusterRole |
| B1 | `/tmp/preflight-demo/last-good/charts/worker` | `charts/worker` (broken) | exit 2, BLOCK, WORK-001+WORK-005 new |
| B2 | `/tmp/preflight-demo/last-good/charts/worker` | `charts/worker` (fixed) | exit 0, PASS, 1 modified Deployment |
| B3 | `charts/worker` (broken) | `charts/worker` (broken) | exit 0, PASS, both pre_existing |

For Track A: `RELEASE_NAME=preflight-kind`, `TARGET_NAMESPACE=preflight-kind`, `KUBE_VERSION=1.37`
For Track B: `RELEASE_NAME=preflight-worker`, `TARGET_NAMESPACE=preflight-gitops-demo`, `KUBE_VERSION=1.37`

## Known gaps (verify in rehearsal)

- **Worker image SCC**: `registry.access.redhat.com/ubi9/nginx-122:latest` must be digest-pinned and verified against the actual restricted SCC in `preflight-gitops-demo` before staging.
- **Argo CD health**: the broken revision stays `Progressing` with sync `Synced`. Wait for `FailedCreate` events and a `0/1` Deployment. Do not wait for `Degraded`.
- **OpenCode provider**: Verify the presenter's configured model can invoke `helm preflight upgrade` via the skill before the demo day.
- **gitops/application.yaml**: Replace `REPLACE_WITH_FULL_DEMO_COMMIT_SHA` with `c6b90e3` before running `openshift stage`.

## License

Apache-2.0 — see upstream [helm-agent-preflight](https://github.com/tosin2013/helm-agent-preflight/blob/main/LICENSE).
