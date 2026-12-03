#!/usr/bin/env bash
# setup-openshift-gitops.sh — install Red Hat OpenShift GitOps operator and
# prepare the demo namespace before running deploy-demo.sh openshift stage.
#
# Usage:
#   bash scripts/setup-openshift-gitops.sh --context <oc-context>
#
# What it does:
#   1. Applies gitops/operator/ (Subscription) via oc apply -k
#   2. Waits for the OpenShift GitOps CSV to reach Succeeded
#   3. Waits for Argo CD pods to be Running in openshift-gitops
#   4. Creates the preflight-gitops-demo namespace if absent
#   5. Prints next-step command for openshift stage
#
# After this script succeeds, run:
#   bash scripts/deploy-demo.sh openshift stage \
#     --context <oc-context> \
#     --last-good-sha c6b90e3 \
#     --broken-sha 1a53494

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

ARGO_NS="openshift-gitops"
DEMO_NS="preflight-gitops-demo"
POLL_INTERVAL=15
CSV_TIMEOUT=300
PODS_TIMEOUT=300

info()   { printf '\033[0;34m[INFO]\033[0m  %s\n' "$*"; }
ok()     { printf '\033[0;32m[OK]\033[0m    %s\n' "$*"; }
warn()   { printf '\033[0;33m[WARN]\033[0m  %s\n' "$*"; }
die()    { printf '\033[0;31m[ERROR]\033[0m %s\n' "$*" >&2; exit 1; }
header() { printf '\n\033[1;37m=== %s ===\033[0m\n' "$*"; }

# ---------------------------------------------------------------------------
# Arg parsing
# ---------------------------------------------------------------------------
CTX=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --context) CTX="$2"; shift 2 ;;
    *) die "Unknown flag: $1" ;;
  esac
done

[[ -n "$CTX" ]] || die "--context is required"

OC="oc --context $CTX --insecure-skip-tls-verify"

# ---------------------------------------------------------------------------
# Step 1 — Apply operator subscription via kustomize
# ---------------------------------------------------------------------------
header "Step 1 — Install OpenShift GitOps operator"

OPERATOR_DIR="$REPO_DIR/gitops/operator"
[[ -d "$OPERATOR_DIR" ]] || die "gitops/operator/ directory not found in repo"

info "Applying: $OPERATOR_DIR"
$OC apply -k "$OPERATOR_DIR"
ok "Subscription applied."

# ---------------------------------------------------------------------------
# Step 2 — Wait for CSV to reach Succeeded
# ---------------------------------------------------------------------------
header "Step 2 — Wait for GitOps CSV to succeed (timeout: ${CSV_TIMEOUT}s)"

elapsed=0
while [[ $elapsed -lt $CSV_TIMEOUT ]]; do
  csv_phase=$($OC get csv -n "$ARGO_NS" \
    -o jsonpath='{range .items[?(@.spec.displayName=="Red Hat OpenShift GitOps")]}{.status.phase}{end}' \
    2>/dev/null || echo "")

  # Also check openshift-operators namespace during install
  if [[ -z "$csv_phase" ]]; then
    csv_phase=$($OC get csv -n openshift-operators \
      --no-headers 2>/dev/null | grep -i gitops | awk '{print $NF}' | head -1 || echo "")
  fi

  printf '  [%3ds] CSV phase: %s\n' "$elapsed" "${csv_phase:-pending}"

  if [[ "$csv_phase" == "Succeeded" ]]; then
    ok "OpenShift GitOps CSV is Succeeded."
    break
  fi

  sleep "$POLL_INTERVAL"
  elapsed=$((elapsed + POLL_INTERVAL))
done

[[ "$csv_phase" == "Succeeded" ]] || \
  die "CSV did not reach Succeeded after ${CSV_TIMEOUT}s. Check: oc get csv -A | grep gitops"

# ---------------------------------------------------------------------------
# Step 3 — Wait for Argo CD pods to be Running
# ---------------------------------------------------------------------------
header "Step 3 — Wait for Argo CD pods in $ARGO_NS (timeout: ${PODS_TIMEOUT}s)"

elapsed=0
while [[ $elapsed -lt $PODS_TIMEOUT ]]; do
  total=$($OC get pods -n "$ARGO_NS" --no-headers 2>/dev/null | wc -l)
  running=$($OC get pods -n "$ARGO_NS" --no-headers 2>/dev/null | \
    grep -c '^.\{1,\} Running ' || true)

  printf '  [%3ds] pods: %s running / %s total\n' "$elapsed" "$running" "$total"

  if [[ $total -gt 0 && $total -eq $running ]]; then
    ok "All $running Argo CD pods are Running."
    break
  fi

  sleep "$POLL_INTERVAL"
  elapsed=$((elapsed + POLL_INTERVAL))
done

if [[ $total -eq 0 || $total -ne $running ]]; then
  warn "Not all Argo CD pods are Running after ${PODS_TIMEOUT}s — check with: oc get pods -n $ARGO_NS"
fi

# ---------------------------------------------------------------------------
# Step 4 — Create demo namespace and grant Argo CD access
# ---------------------------------------------------------------------------
header "Step 4 — Ensure demo namespace and RBAC"

if $OC get namespace "$DEMO_NS" &>/dev/null; then
  ok "Namespace '$DEMO_NS' already exists."
else
  info "Creating namespace '$DEMO_NS'..."
  $OC create namespace "$DEMO_NS"
  ok "Namespace '$DEMO_NS' created."
fi

# The Argo CD application controller must be able to create/update resources
# in the demo namespace. Without this RoleBinding the sync fails with:
# "deployments.apps is forbidden: User cannot create resource in namespace"
ARGOCD_SA="system:serviceaccount:${ARGO_NS}:openshift-gitops-argocd-application-controller"
if $OC get rolebinding argocd-application-controller -n "$DEMO_NS" &>/dev/null; then
  ok "Argo CD RoleBinding already exists in '$DEMO_NS'."
else
  info "Granting Argo CD application controller admin access to '$DEMO_NS'..."
  $OC create rolebinding argocd-application-controller \
    --clusterrole=admin \
    --serviceaccount="${ARGO_NS}:openshift-gitops-argocd-application-controller" \
    -n "$DEMO_NS"
  ok "RoleBinding created — Argo CD can now manage resources in '$DEMO_NS'."
fi

# ---------------------------------------------------------------------------
# Done
# ---------------------------------------------------------------------------
header "Setup complete"
ok "OpenShift GitOps is ready."
printf '\nNext step — stage the demo opening state:\n'
printf '\n  bash scripts/deploy-demo.sh openshift stage \\\n'
printf '    --context %s \\\n' "$CTX"
printf '    --last-good-sha c6b90e3 \\\n'
printf '    --broken-sha 1a53494\n\n'
