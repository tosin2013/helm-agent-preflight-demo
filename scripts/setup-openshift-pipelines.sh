#!/usr/bin/env bash
# setup-openshift-pipelines.sh — install Red Hat OpenShift Pipelines operator
# and prepare the demo namespace before running deploy-demo.sh ci run.
#
# Usage:
#   bash scripts/setup-openshift-pipelines.sh --context <oc-context>
#
# What it does:
#   1. Applies tekton/operator/ (Subscription) via oc apply -k
#   2. Waits for the OpenShift Pipelines CSV to reach Succeeded
#   3. Waits for Tekton controller pods to be Running in openshift-pipelines
#   4. Applies the helm-preflight Task to preflight-gitops-demo namespace
#   5. Prints next-step command for ci run
#
# After this script succeeds, run:
#   bash scripts/deploy-demo.sh ci run --context <oc-context>

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

PIPELINES_NS="openshift-pipelines"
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
# Step 1 — Apply operator subscription
# ---------------------------------------------------------------------------
header "Step 1 — Install OpenShift Pipelines operator"

OPERATOR_DIR="$REPO_DIR/tekton/operator"
[[ -d "$OPERATOR_DIR" ]] || die "tekton/operator/ directory not found in repo"

info "Applying: $OPERATOR_DIR"
$OC apply -k "$OPERATOR_DIR"
ok "Subscription applied."

# ---------------------------------------------------------------------------
# Step 2 — Wait for CSV to reach Succeeded
# ---------------------------------------------------------------------------
header "Step 2 — Wait for Pipelines CSV to succeed (timeout: ${CSV_TIMEOUT}s)"

csv_phase=""
elapsed=0
while [[ $elapsed -lt $CSV_TIMEOUT ]]; do
  csv_phase=$($OC get csv -A --no-headers 2>/dev/null \
    | grep -i 'pipelines-operator' | awk '{print $NF}' | head -1 || echo "")

  printf '  [%3ds] CSV phase: %s\n' "$elapsed" "${csv_phase:-pending}"

  if [[ "$csv_phase" == "Succeeded" ]]; then
    ok "OpenShift Pipelines CSV is Succeeded."
    break
  fi

  sleep "$POLL_INTERVAL"
  elapsed=$((elapsed + POLL_INTERVAL))
done

[[ "$csv_phase" == "Succeeded" ]] || \
  die "CSV did not reach Succeeded after ${CSV_TIMEOUT}s. Check: oc get csv -A | grep pipeline"

# ---------------------------------------------------------------------------
# Step 3 — Wait for Tekton controller pods to be Running
# ---------------------------------------------------------------------------
header "Step 3 — Wait for Tekton pods in $PIPELINES_NS (timeout: ${PODS_TIMEOUT}s)"

total=0
running=0
elapsed=0
while [[ $elapsed -lt $PODS_TIMEOUT ]]; do
  total=$($OC get pods -n "$PIPELINES_NS" --no-headers 2>/dev/null | wc -l || echo 0)
  running=$($OC get pods -n "$PIPELINES_NS" --no-headers 2>/dev/null \
    | grep -c ' Running ' || true)

  printf '  [%3ds] pods: %s running / %s total\n' "$elapsed" "$running" "$total"

  if [[ $total -gt 0 && $total -eq $running ]]; then
    ok "All $running Tekton pods are Running."
    break
  fi

  sleep "$POLL_INTERVAL"
  elapsed=$((elapsed + POLL_INTERVAL))
done

if [[ $total -eq 0 || $total -ne $running ]]; then
  warn "Not all Tekton pods are Running after ${PODS_TIMEOUT}s — check: oc get pods -n $PIPELINES_NS"
fi

# ---------------------------------------------------------------------------
# Step 4 — Ensure demo namespace exists (may already exist from GitOps setup)
# ---------------------------------------------------------------------------
header "Step 4 — Ensure demo namespace"

if $OC get namespace "$DEMO_NS" &>/dev/null; then
  ok "Namespace '$DEMO_NS' already exists."
else
  info "Creating namespace '$DEMO_NS'..."
  $OC create namespace "$DEMO_NS"
  ok "Namespace '$DEMO_NS' created."
fi

# ---------------------------------------------------------------------------
# Step 5 — Apply the helm-preflight Task
# ---------------------------------------------------------------------------
header "Step 5 — Apply helm-preflight Task"

# The Tekton webhook needs a few extra seconds after pods show Running
# to register its endpoints. Retry with backoff.
info "Waiting for Tekton webhook to become ready..."
local webhook_ready=false
for attempt in 1 2 3 4 5; do
  sleep 10
  if $OC apply -f "$REPO_DIR/tekton/task-preflight.yaml" &>/dev/null; then
    webhook_ready=true
    break
  fi
  warn "Webhook not ready yet (attempt $attempt/5) — retrying in 10s..."
done
if [[ "$webhook_ready" == "true" ]]; then
  ok "Task 'helm-preflight' applied to namespace '$DEMO_NS'."
else
  # Final attempt with visible output for diagnostics
  $OC apply -f "$REPO_DIR/tekton/task-preflight.yaml"
  ok "Task 'helm-preflight' applied to namespace '$DEMO_NS'."
fi

# ---------------------------------------------------------------------------
# Done
# ---------------------------------------------------------------------------
header "Setup complete"
ok "OpenShift Pipelines is ready."
printf '\nNext step — run the CI qualification demo:\n'
printf '\n  bash scripts/deploy-demo.sh ci run \\\n'
printf '    --context %s\n\n' "$CTX"
