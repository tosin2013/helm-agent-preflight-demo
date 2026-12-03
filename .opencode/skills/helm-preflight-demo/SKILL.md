---
name: helm-preflight-demo
description: >
  Orchestrate the helm-agent-preflight demo end-to-end for either Track A
  (kind cluster, Helm community audience) or Track B (OpenShift + Argo CD,
  enterprise audience). Use when asked to stage, run a cue (A1 A2 B1 B2 B3),
  deliver, reset, rehearse, or explain any part of this demo. Runs
  deploy-demo.sh and helm preflight upgrade on behalf of the presenter.
license: Apache-2.0
compatibility: >
  helm 4.3.1+ with helm-agent-preflight plugin v0.1.0, conftest 0.71.1+,
  kubectl, jq, git. Track A requires kind cluster context kind-preflight-demo.
  Track B requires OpenShift with Red Hat OpenShift GitOps operator in
  openshift-gitops namespace. Run from repo root. Set KUBECONFIG=/dev/null
  before invoking qualification cues.
metadata:
  upstream-skill: skills/helm-preflight/SKILL.md in helm-agent-preflight plugin
  audience-kind: Helm maintainers and platform engineers evaluating offline chart qualification
  audience-openshift: Enterprise GitOps operators and Red Hat OpenShift users evaluating before-merge gating
---

# helm-preflight-demo skill

## What this demo shows

Two independent walkthroughs demonstrating offline Helm chart qualification
before cluster delivery:

| Track | Environment | Policy violations shown | Primary audience |
|-------|-------------|------------------------|------------------|
| A | Local kind cluster | RBAC-001 (wildcard resources), RBAC-002 (wildcard verbs) | Helm maintainers, platform engineers |
| B | OpenShift + Argo CD | WORK-001 (privileged container), WORK-005 (hostPath volume) | Enterprise GitOps operators, Red Hat OpenShift users |

**Core message for Track A (kind/Helm audience):** The gate catches a new
wildcard ClusterRole before `helm upgrade` runs. The chart never reaches the
cluster until it passes.

**Core message for Track B (OpenShift/enterprise audience):** A chart that
merged without qualification degraded the application. Preflight would have
caught both violations before merge. The delivery chain — PASS report →
human approval → git push → Argo CD sync — is fully evidenced.

## Qualification protocol

For all qualification cues, follow the upstream skill protocol exactly:
load `$SKILL` (the helm-agent-preflight SKILL.md) and apply its mandatory
rules — never infer a verdict, never skip findings, never claim PASS without
a tool-signed fingerprint.

The upstream skill path:
```
$(helm env HELM_PLUGINS)/helm-agent-preflight/skills/helm-preflight/SKILL.md
```

## Environment — set once before any step

```bash
export SKILL="$(helm env HELM_PLUGINS)/helm-agent-preflight/skills/helm-preflight/SKILL.md"
export POLICY_DIR="$(helm env HELM_PLUGINS)/helm-agent-preflight/policies/rego"
export KUBE_VERSION="1.37"

# Track A
export KUBECONTEXT="kind-preflight-demo"
export RELEASE="preflight-kind"
export NAMESPACE="preflight-kind"

# Track B
export OCP_CONTEXT="<your-ocp-context>"   # from: kubectl config get-contexts
export LAST_GOOD_SHA="c6b90e3"
export BROKEN_SHA="1a53494"
```

Verify before starting:
```bash
ls "$SKILL"      && echo "SKILL OK"
ls "$POLICY_DIR" && echo "POLICY_DIR OK"
kubectl config get-contexts "$KUBECONTEXT" 2>/dev/null && echo "kind context OK"
```

## Cue reference

All qualification cues run offline (`KUBECONFIG=/dev/null`).
Run each cue by name — the flags below are what to pass to `helm preflight upgrade`.

| Cue | --from | --to | --release-name | --namespace | Expected verdict |
|-----|--------|------|---------------|-------------|-----------------|
| A1 | `charts/rbac-reader/good` | `charts/rbac-reader/wildcard` | `preflight-kind` | `preflight-kind` | exit 2, BLOCK, RBAC-001+RBAC-002 new |
| A2 | `charts/rbac-reader/good` | `charts/rbac-reader/fixed` | `preflight-kind` | `preflight-kind` | exit 0, PASS, 1 modified ClusterRole |
| B1 | `/tmp/preflight-demo/last-good/charts/worker` | `charts/worker` | `preflight-worker` | `preflight-gitops-demo` | exit 2, BLOCK, WORK-001+WORK-005 new |
| B2 | `/tmp/preflight-demo/last-good/charts/worker` | `charts/worker` | `preflight-worker` | `preflight-gitops-demo` | exit 0, PASS, 1 modified Deployment |
| B3 | `charts/worker` | `charts/worker` | `preflight-worker` | `preflight-gitops-demo` | exit 0, PASS, both pre_existing |
| C1 | `examples/chart-release/v1.4` | `examples/chart-release/v1.5` | `my-reader` | `default` | exit 2, BLOCK, RBAC-001+RBAC-002 — simulates GHSA-8rvj-mm4h-c258 class regression |

For every cue: `--kube-version $KUBE_VERSION`, `--policy-dir $POLICY_DIR`, `--output-file reports/<cue>.json`.

After each cue, report all of the following from the JSON report — read the values, do not infer them:

- `verdict` (PASS / BLOCK)
- `fingerprint`
- `security_findings[]`: for each finding, `rule_id`, `object.name`, `pre_existing`
- `diff_summary`: `added_count`, `modified_count`, `removed_count` — and for each modified object, name the resource and the specific field path that changed (e.g. `ClusterRole/preflight-kind-reader $.rules[0].resources`)
- `evidence.completeness` (COMPLETE / PARTIAL)
- `run_metadata.no_deployment_occurred`

**RBAC-001 and RBAC-002 fire on `"*"` wildcards only** — adding explicit named resources (e.g. `configmaps`) does not trigger them. If the audience asks why adding `configmaps` returned PASS, explain: the policies check for wildcard expansion, not for the presence of specific new resources. A wrong baseline would be needed to flag a new explicit resource as a regression.

**B3 is a control step** — it shows the audience what happens when the wrong baseline is chosen. Narrate: "PASS because both violations already existed in the baseline — the gate only blocks what the candidate *adds*."

## Scripts

All cluster operations go through `scripts/deploy-demo.sh`. Run it; do not
invoke `helm upgrade`, `kubectl apply`, or Argo CD sync commands directly.

```
scripts/deploy-demo.sh kind    stage   --context $KUBECONTEXT
scripts/deploy-demo.sh kind    deliver --context $KUBECONTEXT --report reports/a2.json --candidate charts/rbac-reader/fixed
scripts/deploy-demo.sh kind    reset   --context $KUBECONTEXT

scripts/deploy-demo.sh openshift stage   --context $OCP_CONTEXT --last-good-sha $LAST_GOOD_SHA --broken-sha $BROKEN_SHA
scripts/deploy-demo.sh openshift deliver --context $OCP_CONTEXT --report reports/b2.json --fixed-sha $FIXED_SHA --candidate charts/worker
scripts/deploy-demo.sh openshift reset   --context $OCP_CONTEXT --broken-sha $BROKEN_SHA
```

The deliver subcommand enforces: verdict=PASS + evidence=COMPLETE + chart hash
match (Track A) or chart hash + git SHA content match (Track B) before any
cluster action. If validation fails, it exits without touching the cluster.

**Approval stop:** Always show the full deploy-demo.sh command to the presenter
and wait for explicit confirmation before running any stage, deliver, or reset
subcommand. Never auto-run cluster operations.

## Narration by audience

### Track A — Helm/kind audience

Before A1: "Before this chart reaches Helm, we run an offline comparison
against the last deployed revision. The tool diffs rendered resources and
evaluates them against Rego policies. No cluster is contacted."

After A1 BLOCK: "The policy caught two new wildcards — RBAC-001 on resources
and RBAC-002 on verbs. Both show pre_existing: false, meaning this candidate
introduced them. The baseline didn't have them."

After A2 PASS: "Same checks, same baseline, corrected candidate. The report
records no_deployment_occurred: true — preflight decided; Helm delivers
separately after I approve."

After deliver: "Revision N is live. The ClusterRole now includes configmaps
with the same read-only verbs. The preflight report and the live role are
separate evidence of the same decision."

### Track B — OpenShift/enterprise audience

Opening (Progressing, Pods refused): "This chart merged without a qualification check.
Argo CD applied the Deployment, then OpenShift refused to create its Pods
because the SCC rejected the privileged container and the hostPath volume."

After B1 BLOCK: "Preflight names both violations using the last known good
revision as the baseline. Both are pre_existing: false — introduced by the
candidate, not pre-existing."

After B3 control: "PASS, but both findings are pre_existing: true. The gate
only blocks what the candidate adds. This is why baseline choice matters."

After B2 PASS: "The corrected chart passes the same checks against the same
baseline. This is the exact chart Argo will render after I approve the commit."

After deliver (Healthy): "Argo shows Healthy on the fixed commit. With
preflight gating the change before merge, the broken chart never reaches
Argo CD at all."

## Full demo sequence

Load the detailed step-by-step for each track from references when needed:

- Track A steps: load `references/track-a.md`
- Track B steps: load `references/track-b.md`

## Common failures

| Symptom | Cause | Response |
|---------|-------|----------|
| `plugin "preflight" exited with error`, exit 2 | Expected on BLOCK cues — not an error | Read the report normally |
| `SKILL` variable not set or file missing | Plugin not installed or wrong path | Run `helm plugin list` and verify `preflight` appears at v0.1.0 |
| Hash mismatch on deliver | Chart modified after qualification | Re-run the qualification cue, then deliver with the new report |
| `PARTIAL` evidence | Chart renders unstably | Do not deliver — investigate the chart for non-deterministic templating |
| Argo CD stays Progressing | Sync not triggered or SHA not pushed | Verify `git push` completed and the fixed SHA is on `main` |
| SCC `FailedCreate` events absent | Timing — events may not appear immediately | Wait 30 seconds and re-check with `kubectl get events -n preflight-gitops-demo --field-selector reason=FailedCreate` |
