# Track B — OpenShift + Argo CD (privileged workload)

Audience: Enterprise GitOps operators and Red Hat OpenShift users.
Environment: OpenShift cluster with Red Hat OpenShift GitOps operator in `openshift-gitops` namespace.

Key SHAs:
- `LAST_GOOD_SHA=c6b90e3` — worker v1, SCC-compatible, no violations
- `BROKEN_SHA=1a53494` — worker v2, adds `privileged: true` (WORK-001) + hostPath volume (WORK-005)
- `FIXED_SHA` — committed live by presenter after B2 PASS

## Full sequence

### Stage
```bash
bash scripts/deploy-demo.sh openshift stage \
  --context "$OCP_CONTEXT" \
  --last-good-sha "$LAST_GOOD_SHA" \
  --broken-sha "$BROKEN_SHA"
```
Script: applies AppProject + Application at last-good SHA, waits for Healthy,
extracts last-good chart to `/tmp/preflight-demo/last-good/charts/worker`,
then (after presenter confirmation) advances to broken SHA and waits for Progressing.

Expected opening state: Application Progressing, Deployment `0/1`, `FailedCreate` events in `preflight-gitops-demo` namespace.

Show the SCC rejection:
```bash
kubectl --context "$OCP_CONTEXT" get events -n preflight-gitops-demo \
  --field-selector reason=FailedCreate --sort-by=.lastTimestamp | tail -5
```

Show what the broken revision added vs last-good:
```bash
git diff "$LAST_GOOD_SHA" "$BROKEN_SHA" -- charts/worker/templates/deployment.yaml
```

### Cue B1 — qualify broken candidate (BLOCK)
```bash
KUBECONFIG=/dev/null helm preflight upgrade \
  --from /tmp/preflight-demo/last-good/charts/worker \
  --to   charts/worker \
  --release-name preflight-worker \
  --namespace preflight-gitops-demo \
  --kube-version "$KUBE_VERSION" \
  --policy-dir "$POLICY_DIR" \
  --output-file reports/b1.json
```
Expected: exit 2, BLOCK, WORK-001 + WORK-005 on `Deployment/preflight-worker-worker`, both `pre_existing: false`, evidence COMPLETE.

WORK-001: `securityContext.privileged: true`
WORK-005: `hostPath` volume at `/tmp/demo-data`

### Cue B3 — control (PASS with pre_existing — baseline lesson)
```bash
KUBECONFIG=/dev/null helm preflight upgrade \
  --from charts/worker \
  --to   charts/worker \
  --release-name preflight-worker \
  --namespace preflight-gitops-demo \
  --kube-version "$KUBE_VERSION" \
  --policy-dir "$POLICY_DIR" \
  --output-file reports/b3.json
```
Expected: exit 0, PASS, WORK-001 + WORK-005 both `pre_existing: true`.

Narrate: "PASS because both violations already existed in the baseline — the gate only blocks what the candidate *adds*. This is why the baseline matters: always use the last known good revision as `--from`."

### Apply the fix
Remove from `charts/worker/templates/deployment.yaml`:
- `securityContext.privileged: true`
- The `hostPath` volume (`host-data`) and its `volumeMount`

Presenter reviews the agent's proposed patch and applies it. Do not commit yet — B2 requalifies the local working copy.

### Cue B2 — requalify fixed candidate (PASS)
```bash
KUBECONFIG=/dev/null helm preflight upgrade \
  --from /tmp/preflight-demo/last-good/charts/worker \
  --to   charts/worker \
  --release-name preflight-worker \
  --namespace preflight-gitops-demo \
  --kube-version "$KUBE_VERSION" \
  --policy-dir "$POLICY_DIR" \
  --output-file reports/b2.json
```
Expected: exit 0, PASS, 1 modified Deployment, 0 findings, evidence COMPLETE, `no_deployment_occurred: true`.
Record the fingerprint.

### Publish the fix
```bash
git add charts/worker/
git commit -m "fix: remove privileged and hostPath from worker v2"
git push origin main
export FIXED_SHA=$(git rev-parse HEAD)
```

### Deliver
```bash
bash scripts/deploy-demo.sh openshift deliver \
  --context "$OCP_CONTEXT" \
  --report reports/b2.json \
  --fixed-sha "$FIXED_SHA" \
  --candidate charts/worker
```
Script validates: verdict=PASS, evidence=COMPLETE, chart hash matches report, local chart content matches git SHA byte-for-byte. Then patches Argo CD Application to `$FIXED_SHA` and waits for Healthy.

Expected: Application Healthy at `$FIXED_SHA`, replacement Pod Ready.

### Confirm
```bash
kubectl --context "$OCP_CONTEXT" get application preflight-worker \
  -n openshift-gitops -o jsonpath='{.status.health}{"\n"}'
kubectl --context "$OCP_CONTEXT" get pods -n preflight-gitops-demo
```

Show B1 BLOCK report + B2 PASS report + fixed SHA side by side — three independent evidence records.

### Reset
```bash
bash scripts/deploy-demo.sh openshift reset \
  --context "$OCP_CONTEXT" \
  --broken-sha "$BROKEN_SHA"
```
Expected: Application Progressing at `$BROKEN_SHA`, Pods refused by the SCC. Opening state restored.
