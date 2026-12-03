---
marp: true
theme: default
paginate: true
style: |
  @import url('https://fonts.googleapis.com/css2?family=IBM+Plex+Sans:wght@400;600&family=IBM+Plex+Mono:wght@400;500&display=swap');
  section {
    font-family: 'IBM Plex Sans', 'Liberation Sans', sans-serif;
    background: #FFFFFF;
    color: #082033;
  }
  section.lead {
    background: #EFF5FA;
    text-align: center;
    border-top: 5px solid #B86E08;
  }
  section.lead h1 { color: #082033; font-size: 1.9em; }
  section.lead h2 { color: #4D7A99; font-size: 1.1em; font-weight: 400; }
  section.block { background: #FEF9F0; border-left: 5px solid #C94040; }
  section.pass  { background: #F0FDF6; border-left: 5px solid #1A8F5A; }
  h1 { color: #082033; border-bottom: 2px solid #B86E08; padding-bottom: 0.3em; }
  h2 { color: #082033; }
  h3 { color: #4D7A99; }
  code {
    font-family: 'IBM Plex Mono', monospace;
    background: #EFF5FA;
    border: 1px solid #C8DCE9;
    border-radius: 3px;
    padding: 1px 5px;
    color: #082033;
    font-size: 0.9em;
  }
  pre {
    font-family: 'IBM Plex Mono', monospace;
    background: #082033;
    border-radius: 5px;
    padding: 1em;
    font-size: 0.72em;
    color: #a8c8e8;
    line-height: 1.55;
  }
  .kw  { color: #B86E08; font-weight: 600; }
  .val { color: #1A8F5A; }
  .ok  { color: #1A8F5A; font-weight: 600; }
  .err { color: #C94040; font-weight: 600; }
  table { width: 100%; border-collapse: collapse; font-size: 0.88em; }
  th { background: #082033; color: #E2EAF2; padding: 0.5em 0.75em;
       text-align: left; font-weight: 600; }
  td { padding: 0.4em 0.75em; border-bottom: 1px solid #C8DCE9; color: #082033; }
  tr:nth-child(even) td { background: #F4F8FB; }
  .columns { display: grid; grid-template-columns: 1fr 1fr; gap: 1.5em; }
  footer { color: #4D7A99; font-size: 0.7em; }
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
| **Security reviewers** | JSON report with a SHA-256 fingerprint, pre_existing flag, evidence completeness |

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

<!--
  ┌─────────────────────────────────────────────────────┐
  │  LIVE DEMO SLIDES  — show slides 3–5 during the run │
  │  Slides 6+ are the appendix (full walkthrough deck) │
  └─────────────────────────────────────────────────────┘
-->

## The qualification boundary

`helm preflight upgrade` runs **offline** — no cluster, no deployment.

- Renders baseline and candidate with `helm template`
- Diffs parsed Kubernetes resources
- Evaluates diff against Rego policies via Conftest
- Writes a versioned JSON report: **PASS / BLOCK / INDETERMINATE**

`"no_deployment_occurred": true` is recorded in every report.
The report decides. Helm or Argo CD delivers separately, after human approval.

<!-- Show after A1 BLOCK. Speaker: "The tool ran offline. The cluster was never touched." -->

---

## Why the baseline matters

| Baseline | `--to` | Verdict | Explanation |
|----------|--------|---------|-------------|
| Last-good | Broken | **BLOCK** | Two new violations introduced |
| Broken | Broken | PASS | Both violations pre-existing — gate does not fire |

The B3 control demonstrates this live.
**Freeze the last-good revision as `--from`.** The baseline is what determines what counts as new.

<!-- Show after B3. Speaker: "A PASS coexists with existing violations. The gate only blocks what the candidate adds." -->

---

## Three pieces of evidence

| Step | Evidence |
|------|----------|
| Qualification | B1 BLOCK report — fingerprint, findings, `no_deployment: true` |
| Human approval | Presenter applies patch, commits, pushes fixed SHA |
| Delivery | B2 PASS report + Argo CD Healthy at matching SHA |

Each piece is independent. The report does not cause delivery — the presenter does.

A required preflight check can stop this chart before merge.

<!-- Show at close. Speaker: "Three independent pieces of evidence for the same decision." -->

---

<!-- class: lead -->

## Appendix — full walkthrough deck

The slides that follow cover both tracks in detail.
Reference during rehearsal; use the three slides above during the live run.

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

## Track B opening — Pods refused

The Application was synced to a broken revision *without a qualification check*.

- Argo CD applied the Deployment ✓
- OpenShift's restricted SCC refused to create replacement Pods ✗
- Result: health stays **Progressing**, Deployment `0/1`, `FailedCreate` events

The broken revision added two settings the worker never needed:
- `privileged: true` → WORK-001
- `hostPath` volume → WORK-005

<!-- 
Speaker: "This chart merged without a qualification check. Argo CD applied it, and OpenShift refused the Pods."
-->

---

## Three qualifications — one concept

| Baseline (`--from`) | Candidate (`--to`) | Verdict | Key signal |
|---|---|---|---|
| `last-good` c6b90e3 | `broken` 1a53494 | **BLOCK** | WORK-001, WORK-005 — `pre_existing: false` |
| `broken` 1a53494 | `broken` 1a53494 | **PASS** | Both `pre_existing: true` — gate does not fire |
| `last-good` c6b90e3 | `fixed` HEAD | **PASS** | 0 findings — `no_deployment: true` |

The baseline determines what counts as new. Use the wrong baseline, get a meaningless verdict.

<!--
Speaker: "Three runs. Same tool, same policy. The baseline is the only variable that changes the verdict."
-->

---

<!-- class: block -->

## B1 — BLOCK (Track B)

<pre>
Exit 2
{
  <span class="kw">"verdict"</span>:  <span class="err">"BLOCK"</span>,
  <span class="kw">"findings"</span>: [
    { <span class="kw">"rule_id"</span>: <span class="val">"WORK-001"</span>, <span class="kw">"pre_existing"</span>: <span class="err">false</span> },
    { <span class="kw">"rule_id"</span>: <span class="val">"WORK-005"</span>, <span class="kw">"pre_existing"</span>: <span class="err">false</span> }
  ],
  <span class="kw">"evidence"</span>: <span class="val">"COMPLETE"</span>
}
</pre>

Baseline: last-known-Healthy revision (`c6b90e3`). Candidate: the chart Argo received (`1a53494`).

<!--
Speaker: "Preflight names two new violations in the chart that GitOps received. Both pre_existing: false — the candidate introduced them."
-->

---

## Why the baseline matters — B3 control

Using the **broken** chart as its own baseline:

<pre>
Exit 0
{
  <span class="kw">"verdict"</span>: <span class="ok">"PASS"</span>,
  <span class="kw">"findings"</span>: [
    { <span class="kw">"rule_id"</span>: <span class="val">"WORK-001"</span>, <span class="kw">"pre_existing"</span>: <span class="ok">true</span> },
    { <span class="kw">"rule_id"</span>: <span class="val">"WORK-005"</span>, <span class="kw">"pre_existing"</span>: <span class="ok">true</span> }
  ]
}
</pre>

PASS — both violations are pre-existing. **The gate never fires.**

**Freeze the last-good revision as `--from`.** The baseline determines what counts as new.

<!--
Speaker: "If I baseline against the broken chart, both violations are already present — no block.
This is why choosing the right baseline matters."
-->

---

<!-- class: pass -->

## B2 — PASS (Track B)

Fix removes `privileged: true` and the hostPath volume/mount. `DEMO_REVISION=v2` stays.

<pre>
Exit 0
{
  <span class="kw">"verdict"</span>:         <span class="ok">"PASS"</span>,
  <span class="kw">"diff"</span>:            { <span class="kw">"modified_count"</span>: <span class="val">1</span> },
  <span class="kw">"findings"</span>:        <span class="val">0</span>,
  <span class="kw">"evidence"</span>:        <span class="ok">"COMPLETE"</span>,
  <span class="kw">"no_deployment"</span>:   <span class="ok">true</span>
}
</pre>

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
Speaker: "A required preflight check can stop this chart before merge.
The opening failure is what happens when the check is optional or skipped."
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
