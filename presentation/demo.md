---
marp: true
theme: default
paginate: true
style: |
  section {
    font-family: 'Red Hat Text', 'Liberation Sans', sans-serif;
    background: #1a1a2e;
    color: #e0e0e0;
  }
  section.lead {
    background: #0f3460;
    text-align: center;
  }
  section.lead h1 { color: #e94560; font-size: 2.2em; }
  section.lead h2 { color: #a8dadc; font-size: 1.3em; font-weight: normal; }
  section.block { background: #2d1515; border-left: 6px solid #e94560; }
  section.pass  { background: #0d2d0d; border-left: 6px solid #4caf50; }
  h1 { color: #e94560; }
  h2 { color: #a8dadc; }
  code { background: #2a2a3e; border-radius: 4px; padding: 2px 6px; }
  pre  { background: #2a2a3e; border-radius: 6px; padding: 1em; font-size: 0.75em; }
  table { width: 100%; border-collapse: collapse; }
  th { background: #0f3460; color: #a8dadc; padding: 0.5em; }
  td { padding: 0.4em 0.6em; border-bottom: 1px solid #333; }
  .columns { display: grid; grid-template-columns: 1fr 1fr; gap: 1.5em; }
  footer { color: #666; font-size: 0.7em; }
---

<!-- class: lead -->

# helm-agent-preflight

## Qualify before you deliver

Tosin Akinosho · Red Hat
`github.com/tosin2013/helm-agent-preflight-demo`

<!-- 
Speaker: The first screen is the terminal, not this slide.
Only switch to slides after minute 10 — or not at all for a full terminal run.
-->

---

## What preflight does

`helm preflight upgrade` runs *offline* — no cluster connection, no deployment.

1. Renders baseline and candidate with `helm template`
2. Diffs the parsed Kubernetes resources
3. Evaluates the diff against Rego policies via Conftest
4. Writes a versioned JSON report with a PASS, BLOCK, or INDETERMINATE verdict

A new blocking finding means the candidate *added* a policy violation relative to the baseline.

<!-- 
Speaker: Stress "offline" — the tool runs before Helm or Argo CD touches anything.
The report is the decision artifact; delivery is a separate step the presenter authorizes.
-->

---

## Two audiences, one workflow

| Role | What they see |
|------|--------------|
| **Presenters / platform engineers** | Terminal — qualification commands, OpenCode prompts, deploy script |
| **Helm maintainers** | RBAC gate: wildcard rules blocked before cluster delivery |
| **GitOps operators** | Before-merge gate: broken chart never reaches Argo CD |
| **Security reviewers** | Signed report with fingerprint, pre_existing flag, evidence completeness |

<!-- 
Speaker: Everyone sees the same evidence — the report.
The difference is what they do with it.
-->

---

## Two walkthroughs

### Track A — kind
RBAC escalation: a ClusterRole candidate with wildcard rules blocks, gets fixed, passes, and is delivered by Helm.

### Track B — OpenShift + Argo CD
Privileged workload: an already-Degraded GitOps application shows SCC rejection, the chart is qualified, corrected, and Argo CD recovers to Healthy.

Both walkthroughs require OpenCode. The demo opens on a *failing run* — no slides first.

---

<!-- class: block -->

## A1 — BLOCK (Track A)

```
Exit 2
{
  "verdict": "BLOCK",
  "findings": [
    { "rule_id": "RBAC-001", "pre_existing": false },
    { "rule_id": "RBAC-002", "pre_existing": false }
  ],
  "evidence": "COMPLETE"
}
```

Candidate `charts/rbac-reader/wildcard` widened all three fields to `["*"]`.

<!-- 
Speaker: "The policy caught two new wildcards — RBAC-001 on resources and RBAC-002 on verbs.
Both show pre_existing: false, meaning the candidate introduced them."
-->

---

## The fix (Track A)

<div class="columns">

**Wildcard candidate (BLOCKED)**

```yaml
rules:
  - apiGroups: ["*"]
    resources: ["*"]
    verbs: ["*"]
```

**Fixed candidate (PASS)**

```yaml
rules:
  - apiGroups: [""]
    resources:
      - pods
      - services
      - configmaps
    verbs: ["get", "list", "watch"]
```

</div>

One resource added. Wildcards removed. The same read-only intent, expressed explicitly.

<!-- 
Speaker: "The agent used the actual findings to propose this edit.
This patch adds one resource and keeps the role read-only."
-->

---

<!-- class: pass -->

## A2 — PASS (Track A)

```
Exit 0
{
  "verdict": "PASS",
  "diff": { "modified_count": 1 },
  "findings": 0,
  "evidence": "COMPLETE",
  "no_deployment": true
}
```

Same baseline. Same policies. Corrected candidate.

<!-- 
Speaker: "The same checks now pass against the same baseline.
no_deployment_occurred: true — preflight decided; Helm delivers separately."
-->

---

## kind deliver (Track A)

```bash
bash scripts/deploy-demo.sh kind deliver \
  --context kind-preflight-demo \
  --report reports/a2.json \
  --candidate charts/rbac-reader/fixed
```

The script validates the report hash before running `helm upgrade`.

```
REVISION  STATUS    CHART               DESCRIPTION
1         superseded rbac-reader-1.0.0  Install complete
2         deployed   rbac-reader-2.0.1  Upgrade complete
```

Live ClusterRole now includes `configmaps` with `get`, `list`, `watch`.

<!-- 
Speaker: "Preflight made the decision, and Helm performed the upgrade I approved.
Two separate pieces of evidence for the same decision."
-->

---

## Track B opening — Degraded

The Application was synced to a broken revision *without a qualification check*.

- Argo CD applied the Deployment ✓
- OpenShift's restricted SCC refused to create replacement Pods ✗
- Result: stalled rollout, `FailedCreate` events, **Degraded**

The broken revision added two settings the worker never needed:
- `privileged: true` → WORK-001
- `hostPath` volume → WORK-005

<!-- 
Speaker: "This chart merged without a qualification check, and the application is Degraded."
-->

---

<!-- class: block -->

## B1 — BLOCK (Track B)

```
Exit 2
{
  "verdict": "BLOCK",
  "findings": [
    { "rule_id": "WORK-001", "pre_existing": false },
    { "rule_id": "WORK-005", "pre_existing": false }
  ],
  "evidence": "COMPLETE"
}
```

Baseline: last-known-Healthy revision. Candidate: the chart Argo received.

<!-- 
Speaker: "Preflight names two new violations in the chart that GitOps received."
-->

---

## Why the baseline matters — B3 control

Using the **broken** chart as its own baseline:

```
Exit 0  { "verdict": "PASS",
  "findings": [
    { "rule_id": "WORK-001", "pre_existing": true },
    { "rule_id": "WORK-005", "pre_existing": true }
  ]
}
```

PASS — both violations are pre-existing. The gate never fires.

**Freeze the last-good revision as `--from`.** The baseline determines what counts as new.

<!-- 
Speaker: "If I baseline against the broken chart, both violations are already present — no block.
This is why choosing the right baseline matters."
-->

---

<!-- class: pass -->

## B2 — PASS (Track B)

Fix removes `privileged: true` and the hostPath volume/mount. `DEMO_REVISION=v2` stays.

```
Exit 0
{
  "verdict": "PASS",
  "diff": { "modified_count": 1 },
  "findings": 0,
  "evidence": "COMPLETE",
  "no_deployment": true
}
```

Same last-good baseline. Corrected candidate, not yet published.

---

## Publish and deliver (Track B)

```bash
git add charts/worker/
git commit -m "fix: remove privileged and hostPath from worker v2"
git push origin main
FIXED_SHA=$(git rev-parse HEAD)

bash scripts/deploy-demo.sh openshift deliver \
  --context <ocp-context> \
  --report reports/b2.json \
  --fixed-sha "$FIXED_SHA" \
  --candidate charts/worker
```

Script verifies local chart content matches the pushed SHA before syncing.
Argo CD reaches **Healthy** at the fixed commit.

<!-- 
Speaker: "I approve the Git change, and Argo takes it from here."
-->

---

## Three pieces of evidence

| Step | Evidence |
|------|----------|
| Qualification | B1 BLOCK report — fingerprint, findings, `no_deployment: true` |
| Human approval | Presenter applies patch, commits, pushes fixed SHA |
| Delivery | B2 PASS report + Argo CD Healthy at matching SHA |

Each piece is independent. The report does not cause delivery — the presenter does.

<!-- 
Speaker: "Preflight decided, I authorized the change, and Argo delivered it."
-->

---

<!-- class: lead -->

## With the gate

```
charts/worker (broken) ──→ preflight BLOCK ──→ fix ──→ preflight PASS
                                                            │
                                                     presenter approves
                                                            │
                                                    git push (fixed SHA)
                                                            │
                                                     Argo CD Healthy ✓
```

## Without the gate

```
charts/worker (broken) ──→ merge ──→ Argo CD Degraded ✗
```

<!-- 
Speaker: "With preflight gating the change before merge, the broken chart never reaches Argo CD at all.
That opening failure is what happens without the gate."
-->

---

## What PASS covers — and what it does not

**PASS means:** all configured offline checks passed for the diff between baseline and candidate.

**PASS does not mean:**
- Cluster admission will succeed (SCC, PSA, webhooks are live-cluster concerns)
- The deployment will roll out successfully
- Full policy coverage (parser processes one resource per Helm document separator)

Use preflight as the before-merge gate. Use cluster admission, rollout status, and application health as the delivery-time gate.

---

## Resources

| Item | Location |
|------|----------|
| Plugin source | `github.com/tosin2013/helm-agent-preflight` |
| Demo repo | `github.com/tosin2013/helm-agent-preflight-demo` |
| Skill file | `skills/helm-preflight/SKILL.md` in plugin source |
| Qualification reference | xref:qualification-reference.adoc[docs] |
| Speaker notes | xref:speaker-notes.adoc[docs] |

License: Apache-2.0
