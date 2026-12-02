# Track A — kind cluster (RBAC escalation)

Audience: Helm maintainers and platform engineers.
Environment: local kind cluster named `preflight-demo`, context `kind-preflight-demo`.

## Full sequence

### Stage
```bash
bash scripts/deploy-demo.sh kind stage --context "$KUBECONTEXT"
```
Expected: release `preflight-kind` installed or upgraded in namespace `preflight-kind`.
Live ClusterRole shows explicit `pods` and `services` with `get`, `list`, `watch` — no configmaps, no wildcards.

### Cue A1 — qualify wildcard candidate (BLOCK)
```bash
KUBECONFIG=/dev/null helm preflight upgrade \
  --from charts/rbac-reader/good \
  --to   charts/rbac-reader/wildcard \
  --release-name preflight-kind \
  --namespace preflight-kind \
  --kube-version "$KUBE_VERSION" \
  --policy-dir "$POLICY_DIR" \
  --output-file reports/a1.json
```
Expected: exit 2, BLOCK, RBAC-001 + RBAC-002 on `ClusterRole/preflight-kind-reader`, both `pre_existing: false`, evidence COMPLETE.

What changed: candidate set `apiGroups`, `resources`, and `verbs` all to `["*"]`.

### Apply the fix
The fixed chart is at `charts/rbac-reader/fixed/templates/rbac.yaml`.
Inspect to confirm explicit rules: `apiGroups: [""]`, `resources: ["pods","services","configmaps"]`, `verbs: ["get","list","watch"]`.

In a real workflow the presenter applies and commits the agent's proposed patch here.

### Cue A2 — requalify fixed candidate (PASS)
```bash
KUBECONFIG=/dev/null helm preflight upgrade \
  --from charts/rbac-reader/good \
  --to   charts/rbac-reader/fixed \
  --release-name preflight-kind \
  --namespace preflight-kind \
  --kube-version "$KUBE_VERSION" \
  --policy-dir "$POLICY_DIR" \
  --output-file reports/a2.json
```
Expected: exit 0, PASS, 1 modified ClusterRole, 0 findings, evidence COMPLETE, `no_deployment_occurred: true`.
Record the fingerprint.

### Deliver
```bash
bash scripts/deploy-demo.sh kind deliver \
  --context "$KUBECONTEXT" \
  --report reports/a2.json \
  --candidate charts/rbac-reader/fixed
```
Script validates: verdict=PASS, evidence=COMPLETE, chart hash matches report.
Expected: `helm upgrade` runs, Helm history shows new revision, live ClusterRole includes `configmaps`.

### Confirm
```bash
helm history "$RELEASE" --kube-context "$KUBECONTEXT" --namespace "$NAMESPACE"
kubectl --context "$KUBECONTEXT" get clusterrole "${RELEASE}-reader" -o yaml
```
Show the A2 report beside the live ClusterRole.
Two independent evidence records: report (pre-delivery, offline) + Helm history (post-delivery).

### Reset
```bash
bash scripts/deploy-demo.sh kind reset --context "$KUBECONTEXT"
```
Expected: ClusterRole back to `pods` + `services` only. Ready for another run.
