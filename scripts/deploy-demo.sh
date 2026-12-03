#!/usr/bin/env bash
# deploy-demo.sh — presenter-operated entry point for helm-agent-preflight demo.
#
# Usage:
#   deploy-demo.sh kind    stage   --context CTX [--namespace NS] [--release NAME]
#   deploy-demo.sh kind    deliver --context CTX --report FILE --candidate PATH [--namespace NS] [--release NAME]
#   deploy-demo.sh kind    reset   --context CTX [--namespace NS] [--release NAME]
#   deploy-demo.sh openshift stage   --context CTX --last-good-sha SHA --broken-sha SHA [--argo-ns NS] [--demo-ns NS]
#   deploy-demo.sh openshift deliver --context CTX --report FILE --fixed-sha SHA [--argo-app NAME] [--argo-ns NS] [--demo-ns NS]
#   deploy-demo.sh openshift reset   --context CTX --broken-sha SHA [--last-good-sha SHA] [--argo-app NAME] [--argo-ns NS]
#   deploy-demo.sh ci      run     --context CTX [--demo-ns NS]
#   deploy-demo.sh ci      reset   --context CTX [--demo-ns NS]
#
# Constraints:
#   - Never publishes to Git
#   - Never applies a broken chart to kind
#   - Delivery requires PASS + COMPLETE evidence before any cluster action
#   - All kubectl/helm calls use the explicitly provided --context

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

# ---------------------------------------------------------------------------
# Defaults
# ---------------------------------------------------------------------------
KIND_NAMESPACE="preflight-kind"
KIND_RELEASE="preflight-kind"
OCP_DEMO_NS="preflight-gitops-demo"
OCP_ARGO_NS="openshift-gitops"
OCP_ARGO_APP="preflight-worker"
POLL_INTERVAL=10

# ---------------------------------------------------------------------------
# Logging helpers
# ---------------------------------------------------------------------------
info()  { printf '\033[0;34m[INFO]\033[0m  %s\n' "$*"; }
ok()    { printf '\033[0;32m[OK]\033[0m    %s\n' "$*"; }
warn()  { printf '\033[0;33m[WARN]\033[0m  %s\n' "$*"; }
die()   { printf '\033[0;31m[ERROR]\033[0m %s\n' "$*" >&2; exit 1; }
header(){ printf '\n\033[1;37m=== %s ===\033[0m\n' "$*"; }

# ---------------------------------------------------------------------------
# Prerequisites
# ---------------------------------------------------------------------------
check_prerequisites() {
  local missing=0
  for tool in helm kubectl jq git; do
    if ! command -v "$tool" &>/dev/null; then
      warn "Missing required tool: $tool"
      missing=1
    fi
  done
  if ! helm preflight --help &>/dev/null 2>&1; then
    warn "helm preflight plugin not found — run: helm plugin install /path/to/helm-agent-preflight"
    missing=1
  fi
  [[ $missing -eq 0 ]] || die "Install missing tools and retry."
  ok "Prerequisites satisfied (helm, kubectl, jq, git, helm-preflight)"
}

check_context() {
  local ctx="$1"
  info "Verifying cluster context: $ctx"
  if ! kubectl --context "$ctx" cluster-info --request-timeout=10s &>/dev/null; then
    die "Cannot reach cluster with context '$ctx'. Check KUBECONFIG and token."
  fi
  ok "Context '$ctx' is reachable."
}

# ---------------------------------------------------------------------------
# Report validation
# ---------------------------------------------------------------------------
validate_pass_report() {
  local report="$1"

  [[ -f "$report" ]] || die "Report file not found: $report"
  jq empty "$report" 2>/dev/null || die "Report is not valid JSON: $report"

  local verdict completeness fingerprint from_path to_path release namespace
  verdict=$(jq -r '.verdict' "$report")
  completeness=$(jq -r '.evidence.completeness' "$report")
  fingerprint=$(jq -r '.fingerprint' "$report")
  from_path=$(jq -r '.inputs.from_chart.path' "$report")
  to_path=$(jq -r '.inputs.to_chart.path' "$report")
  release=$(jq -r '.inputs.release_name' "$report")
  namespace=$(jq -r '.inputs.namespace' "$report")

  header "Report Validation"
  printf '  Verdict:      %s\n' "$verdict"
  printf '  Completeness: %s\n' "$completeness"
  printf '  Fingerprint:  %s\n' "$fingerprint"
  printf '  From:         %s\n' "$from_path"
  printf '  To:           %s\n' "$to_path"
  printf '  Release:      %s\n' "$release"
  printf '  Namespace:    %s\n' "$namespace"

  [[ "$verdict" == "PASS" ]] || die "Report verdict is '$verdict', not PASS. Delivery blocked."
  [[ "$completeness" == "COMPLETE" ]] || die "Report evidence is '$completeness', not COMPLETE. Delivery blocked."

  ok "Report is PASS with COMPLETE evidence."
}

# ---------------------------------------------------------------------------
# Directory hash — replicates internal/hash/hash.go hashDir exactly:
#   sorted walk, hash each file, write "<file_hash>  <abs_path>\n" to aggregator
# ---------------------------------------------------------------------------
compute_chart_hash() {
  local dir="$1"
  # Use the path exactly as given — the plugin bakes the path string into the hash,
  # so relative vs absolute must match what was passed to --from/--to at run time.
  {
    find "$dir" -type f | LC_ALL=C sort | while IFS= read -r file; do
      local fhash
      fhash=$(sha256sum "$file" | awk '{print $1}')
      printf '%s  %s\n' "$fhash" "$file"
    done
  } | sha256sum | awk '{print $1}'
}

verify_report_matches_chart() {
  local report="$1"
  local candidate_dir="$2"

  info "Verifying candidate chart matches report inputs..."
  local report_hash report_to_path actual_hash
  report_hash=$(jq -r '.inputs.to_chart.sha256' "$report")
  # Re-hash using the exact path the plugin recorded — not the caller-supplied path.
  # This ensures relative vs absolute path form matches what the plugin used.
  report_to_path=$(jq -r '.inputs.to_chart.path' "$report")

  if [[ ! -d "$report_to_path" ]]; then
    # Fallback: use caller-supplied candidate path if report path is inaccessible
    report_to_path="$candidate_dir"
    warn "Report path '$report_to_path' not accessible; hashing '$candidate_dir' instead."
  fi

  actual_hash=$(compute_chart_hash "$report_to_path")

  if [[ "$report_hash" != "$actual_hash" ]]; then
    printf '  Report path:  %s\n' "$report_to_path"
    printf '  Report hash:  %s\n' "$report_hash"
    printf '  Actual hash:  %s\n' "$actual_hash"
    die "Chart at '$report_to_path' does not match the report's '--to' input hash. Chart may have changed since qualification."
  fi
  ok "Chart hash matches report (${actual_hash:0:16}...)."
}

# ---------------------------------------------------------------------------
# Git chart extraction and content comparison
# ---------------------------------------------------------------------------
extract_git_chart() {
  local sha="$1"
  local chart_path="$2"
  local dest_dir="$3"

  mkdir -p "$dest_dir"
  info "Extracting git $sha:$chart_path → $dest_dir"
  git -C "$REPO_DIR" archive "$sha" "$chart_path" | tar -x -C "$dest_dir"
  ok "Chart extracted."
}

verify_chart_content_matches_git() {
  local candidate_dir="$1"
  local fixed_sha="$2"
  local chart_path_in_repo="$3"

  local tmpdir=""
  tmpdir=$(mktemp -d /tmp/preflight-git-verify-XXXXXX)
  trap '[[ -n "${tmpdir:-}" ]] && rm -rf "$tmpdir"' RETURN

  info "Extracting $fixed_sha:$chart_path_in_repo for content comparison..."
  git -C "$REPO_DIR" archive "$fixed_sha" "$chart_path_in_repo" | tar -x -C "$tmpdir"

  info "Comparing local candidate against git SHA $fixed_sha..."
  if ! diff -r --brief "$candidate_dir" "$tmpdir/$chart_path_in_repo" >/dev/null 2>&1; then
    diff -r "$candidate_dir" "$tmpdir/$chart_path_in_repo" || true
    die "Local candidate chart differs from git SHA $fixed_sha. Publish the corrected chart and use that SHA."
  fi
  ok "Local candidate matches git SHA $fixed_sha (content identical)."
}

# ---------------------------------------------------------------------------
# Argo CD CLI helpers
# ---------------------------------------------------------------------------

# Returns 0 if the argocd CLI is configured and usable (server + auth).
argocd_is_configured() {
  argocd context --short 2>/dev/null | grep -q '.' && \
    argocd app list &>/dev/null
}

# Print rich application status via argocd CLI (operation result + resource tree).
# Falls back silently if argocd is not configured.
# Print rich ArgoCD application status extracted from the Application CR via kubectl.
# Works without the argocd CLI — extracts operation result, sync revision, health
# message, and resource-level status from the CR's .status fields.
# Falls back to argocd CLI if configured (port-forward or working login).
argo_show_status() {
  local app_name="$1"
  local ctx="${2:-}"
  local argo_ns="${3:-openshift-gitops}"

  if argocd_is_configured 2>/dev/null; then
    printf '\n\033[1;37m=== ArgoCD Application Status ===\033[0m\n'
    argocd app get "$app_name" --show-operation 2>/dev/null || true
    printf '\n'
    return 0
  fi

  # kubectl fallback — extract the same info from the Application CR
  if [[ -z "$ctx" ]]; then return 0; fi
  printf '\n\033[1;37m=== ArgoCD Application Status ===\033[0m\n'

  # Operation result
  local op_phase op_message sync_rev
  op_phase=$(kubectl --context "$ctx" get application "$app_name" -n "$argo_ns" \
    -o jsonpath='{.status.operationState.phase}' 2>/dev/null || echo "unknown")
  op_message=$(kubectl --context "$ctx" get application "$app_name" -n "$argo_ns" \
    -o jsonpath='{.status.operationState.message}' 2>/dev/null || echo "")
  sync_rev=$(kubectl --context "$ctx" get application "$app_name" -n "$argo_ns" \
    -o jsonpath='{.status.sync.revision}' 2>/dev/null || echo "unknown")
  printf '  Operation phase:  %s\n' "$op_phase"
  printf '  Sync revision:    %s\n' "$sync_rev"
  [[ -n "$op_message" ]] && printf '  Operation message: %s\n' "$op_message"

  # Health + sync summary
  local health sync
  health=$(kubectl --context "$ctx" get application "$app_name" -n "$argo_ns" \
    -o jsonpath='{.status.health.status}' 2>/dev/null || echo "unknown")
  sync=$(kubectl --context "$ctx" get application "$app_name" -n "$argo_ns" \
    -o jsonpath='{.status.sync.status}' 2>/dev/null || echo "unknown")
  printf '  Health status:    %s\n' "$health"
  printf '  Sync status:      %s\n' "$sync"

  # Per-resource breakdown from .status.resources[]
  printf '\n  %-8s %-20s %-36s %-12s %-12s\n' "GROUP" "KIND" "NAME" "SYNC" "HEALTH"
  kubectl --context "$ctx" get application "$app_name" -n "$argo_ns" \
    -o jsonpath='{range .status.resources[*]}{.group}{"\t"}{.kind}{"\t"}{.name}{"\t"}{.status}{"\t"}{.health.status}{"\n"}{end}' \
    2>/dev/null | while IFS=$'\t' read -r group kind name status health_r; do
      printf '  %-8s %-20s %-36s %-12s %-12s\n' "$group" "$kind" "$name" "$status" "${health_r:-—}"
    done
  printf '\n'
}

# Print per-resource sync and health detail from the ArgoCD resource tree.
# When the AI reads this it can explain exactly which resource is failing and why.
argo_show_resources() {
  local app_name="$1"
  local ctx="$2"
  local demo_ns="$3"
  if argocd_is_configured 2>/dev/null; then
    printf '\n\033[1;37m=== Resource Tree ===\033[0m\n'
    argocd app resources "$app_name" 2>/dev/null || true
    printf '\n'
  fi
  # Always show Deployment rollout status and FailedCreate events via kubectl
  # so the broken state is visible even without argocd CLI.
  printf '\033[1;37m=== Deployment rollout status ===\033[0m\n'
  kubectl --context "$ctx" rollout status deployment -n "$demo_ns" --timeout=5s 2>/dev/null || true
  printf '\033[1;37m=== SCC rejection events ===\033[0m\n'
  kubectl --context "$ctx" get events -n "$demo_ns" \
    --field-selector reason=FailedCreate \
    --sort-by=.lastTimestamp 2>/dev/null | tail -3 || true
}

# ---------------------------------------------------------------------------
# Argo CD polling
# ---------------------------------------------------------------------------
wait_for_argo_health() {
  local ctx="$1"
  local argo_ns="$2"
  local app_name="$3"
  local target_health="$4"
  local timeout_s="$5"

  info "Waiting for Application '$app_name' to reach health '$target_health' (timeout ${timeout_s}s)..."
  local elapsed=0
  while [[ $elapsed -lt $timeout_s ]]; do
    local current_health
    current_health=$(kubectl --context "$ctx" get application "$app_name" \
      -n "$argo_ns" -o jsonpath='{.status.health.status}' 2>/dev/null || echo "Unknown")
    printf '  [%3ds] health=%s\n' "$elapsed" "$current_health"
    if [[ "$current_health" == "$target_health" ]]; then
      ok "Application '$app_name' is $target_health."
      argo_show_status "$app_name" "$ctx" "$argo_ns"
      return 0
    fi
    sleep "$POLL_INTERVAL"
    elapsed=$((elapsed + POLL_INTERVAL))
  done
  die "Timed out after ${timeout_s}s waiting for '$app_name' to reach $target_health (last: $current_health)."
}

# Wait for a broken (SCC-rejecting) revision to be visible in ArgoCD.
# ArgoCD health stays "Progressing" when SCC blocks pods at admission —
# ProgressDeadlineExceeded never fires because no Pod objects are created.
# Accept either Degraded (timeout fires) or Progressing+Synced (SCC blocks).
wait_for_argo_broken() {
  local ctx="$1"
  local argo_ns="$2"
  local app_name="$3"
  local timeout_s="$4"

  info "Waiting for Application '$app_name' to reach broken state (Degraded or Progressing+Synced, timeout ${timeout_s}s)..."
  local elapsed=0
  while [[ $elapsed -lt $timeout_s ]]; do
    local current_health current_sync
    current_health=$(kubectl --context "$ctx" get application "$app_name" \
      -n "$argo_ns" -o jsonpath='{.status.health.status}' 2>/dev/null || echo "Unknown")
    current_sync=$(kubectl --context "$ctx" get application "$app_name" \
      -n "$argo_ns" -o jsonpath='{.status.sync.status}' 2>/dev/null || echo "Unknown")
    printf '  [%3ds] health=%s sync=%s\n' "$elapsed" "$current_health" "$current_sync"
    if [[ "$current_health" == "Degraded" ]]; then
      ok "Application '$app_name' is Degraded (broken revision applied)."
      argo_show_status "$app_name" "$ctx" "$argo_ns"
      return 0
    fi
    # SCC blocks pods at admission — ArgoCD stays Progressing with sync=Synced
    if [[ "$current_health" == "Progressing" && "$current_sync" == "Synced" ]]; then
      ok "Application '$app_name' is Progressing+Synced — broken revision applied, SCC blocking pods at admission."
      # Show full resource detail so an AI assistant reading this output can explain
      # exactly which resource is blocked and why (SCC FailedCreate on the Deployment RS)
      argo_show_status "$app_name" "$ctx" "$argo_ns"
      return 0
    fi
    sleep "$POLL_INTERVAL"
    elapsed=$((elapsed + POLL_INTERVAL))
  done
  die "Timed out after ${timeout_s}s waiting for '$app_name' to reach broken state (last: health=$current_health sync=$current_sync)."
}

argo_sync() {
  local ctx="$1"
  local argo_ns="$2"
  local app_name="$3"
  local target_sha="$4"

  if argocd_is_configured 2>/dev/null; then
    info "Syncing '$app_name' to $target_sha via argocd CLI..."
    # Patch the targetRevision first so the CLI sync uses the right revision
    kubectl --context "$ctx" patch application "$app_name" -n "$argo_ns" \
      --type=merge \
      -p "{\"spec\":{\"source\":{\"targetRevision\":\"$target_sha\"}}}" &>/dev/null
    # argocd app sync streams live progress — good output for AI readers
    argocd app sync "$app_name" --revision "$target_sha" --prune=false --async 2>/dev/null \
      || {
        # Fall through to kubectl patch if CLI sync fails (e.g. already in sync)
        kubectl --context "$ctx" patch application "$app_name" -n "$argo_ns" \
          --type=merge \
          -p "{\"operation\":{\"initiatedBy\":{\"username\":\"deploy-demo\"},\"sync\":{\"revision\":\"$target_sha\",\"prune\":false,\"dryRun\":false}}}" \
          &>/dev/null
      }
  else
    info "Patching Application '$app_name' targetRevision → $target_sha"
    kubectl --context "$ctx" patch application "$app_name" -n "$argo_ns" \
      --type=merge \
      -p "{\"spec\":{\"source\":{\"targetRevision\":\"$target_sha\"}}}"

    info "Triggering manual sync via operation patch..."
    kubectl --context "$ctx" patch application "$app_name" -n "$argo_ns" \
      --type=merge \
      -p "{\"operation\":{\"initiatedBy\":{\"username\":\"deploy-demo\"},\"sync\":{\"revision\":\"$target_sha\",\"prune\":false,\"dryRun\":false}}}"
  fi

  ok "Sync triggered for $target_sha."
}

# ---------------------------------------------------------------------------
# kind modes
# ---------------------------------------------------------------------------
kind_stage() {
  local ctx="$1" ns="$2" release="$3"
  local good_chart="$REPO_DIR/charts/rbac-reader/good"

  header "kind stage"
  check_prerequisites
  check_context "$ctx"

  [[ -d "$good_chart" ]] || die "Good chart not found: $good_chart"

  info "Installing/resetting release '$release' in namespace '$ns'..."
  helm upgrade --install "$release" "$good_chart" \
    --kube-context "$ctx" \
    --namespace "$ns" \
    --create-namespace \
    --wait --timeout 90s

  header "Live ClusterRole"
  kubectl --context "$ctx" get clusterrole "$release-reader" -o yaml

  ok "kind stage complete — release '$release' installed in namespace '$ns'."
  printf '\nQualification commands for Track A:\n'
  printf '  A1 (should BLOCK): helm preflight upgrade \\\n'
  printf '       --from %s/charts/rbac-reader/good \\\n' "$REPO_DIR"
  printf '       --to   %s/charts/rbac-reader/wildcard \\\n' "$REPO_DIR"
  printf '       --release-name %s --namespace %s \\\n' "$release" "$ns"
  printf '       --kube-version 1.37 \\\n'
  printf '       --policy-dir %s \\\n' "$(helm env HELM_PLUGINS)/helm-agent-preflight/policies/rego"
  printf '       --output-file %s/reports/a1.json || printf "Exit %%s\\n" $?\n' "$REPO_DIR"
}

kind_deliver() {
  local ctx="$1" ns="$2" release="$3" report="$4" candidate="$5"

  header "kind deliver"
  check_prerequisites
  check_context "$ctx"
  validate_pass_report "$report"
  verify_report_matches_chart "$report" "$candidate"

  # Use the path the report recorded — not the caller-supplied candidate —
  # so delivery is always bound to the exact qualified artifact.
  local qualified_path
  qualified_path=$(jq -r '.inputs.to_chart.path' "$report")
  info "Delivering qualified chart '$qualified_path' as release '$release'..."
  helm upgrade "$release" "$qualified_path" \
    --kube-context "$ctx" \
    --namespace "$ns" \
    --wait --timeout 90s

  header "Helm History"
  helm history "$release" --kube-context "$ctx" --namespace "$ns"

  header "Live ClusterRole"
  kubectl --context "$ctx" get clusterrole "$release-reader" -o yaml

  ok "kind deliver complete — qualified chart is now live."
}

kind_reset() {
  local ctx="$1" ns="$2" release="$3"
  local good_chart="$REPO_DIR/charts/rbac-reader/good"

  header "kind reset"
  check_prerequisites
  check_context "$ctx"

  info "Resetting release '$release' to good baseline..."
  helm upgrade "$release" "$good_chart" \
    --kube-context "$ctx" \
    --namespace "$ns" \
    --wait --timeout 90s

  header "Live ClusterRole (should be baseline)"
  kubectl --context "$ctx" get clusterrole "$release-reader" -o yaml

  ok "kind reset complete — good baseline is restored."
}

# ---------------------------------------------------------------------------
# openshift modes
# ---------------------------------------------------------------------------
openshift_stage() {
  local ctx="$1" argo_ns="$2" demo_ns="$3" last_good_sha="$4" broken_sha="$5"
  local extract_dir="/tmp/preflight-demo/last-good"

  header "openshift stage"
  check_prerequisites
  check_context "$ctx"

  # Verify the target namespace exists
  kubectl --context "$ctx" get namespace "$demo_ns" &>/dev/null \
    || die "Target namespace '$demo_ns' does not exist. Create it and configure RBAC/SCC before staging."

  # Verify openshift-gitops namespace and Application CRD are available
  kubectl --context "$ctx" get namespace "$argo_ns" &>/dev/null \
    || die "Argo CD namespace '$argo_ns' not found. Install the Red Hat OpenShift GitOps operator first."

  # Stage last-good: patch application.yaml and apply
  info "Applying AppProject and Application at last-good SHA: $last_good_sha"
  local app_yaml
  app_yaml=$(mktemp /tmp/preflight-app-XXXXXX.yaml)
  sed "s/REPLACE_WITH_FULL_DEMO_COMMIT_SHA/$last_good_sha/" \
    "$REPO_DIR/gitops/application.yaml" > "$app_yaml"

  kubectl --context "$ctx" apply -f "$REPO_DIR/gitops/appproject.yaml"
  kubectl --context "$ctx" apply -f "$app_yaml"
  rm -f "$app_yaml"

  # Trigger initial sync to last-good (refresh=normal only re-fetches repo; argo_sync triggers the actual sync)
  argo_sync "$ctx" "$argo_ns" "$OCP_ARGO_APP" "$last_good_sha"

  wait_for_argo_health "$ctx" "$argo_ns" "$OCP_ARGO_APP" "Healthy" 300

  # Confirm the applied SHA matches last-good intent — health alone is not sufficient
  local applied_sha
  applied_sha=$(kubectl --context "$ctx" get application "$OCP_ARGO_APP" \
    -n "$argo_ns" -o jsonpath='{.status.sync.revision}' 2>/dev/null || echo "unknown")
  if [[ "$applied_sha" != "$last_good_sha"* ]]; then
    die "Application synced to unexpected SHA '$applied_sha', expected '$last_good_sha'. Re-run openshift stage."
  fi
  ok "Last-good SHA $last_good_sha is Healthy and confirmed synced."

  # Extract last-good chart locally for qualification
  extract_git_chart "$last_good_sha" "charts/worker" "$extract_dir"
  ok "Last-good chart available at: $extract_dir/charts/worker"

  # Failure-staging step — requires explicit confirmation (or --yes flag)
  header "Failure Staging"
  printf '\033[0;33mAbout to stage broken revision %s — OpenShift will reject the Pods and Argo CD health will stay Progressing.\033[0m\n' "$broken_sha"
  if [[ "${YES:-false}" == "true" ]]; then
    info "Auto-confirming (--yes flag set)."
  else
    printf 'Continue? [y/N] '
    read -r confirm
    [[ "${confirm,,}" == "y" ]] || { info "Aborted by presenter."; exit 0; }
  fi

  argo_sync "$ctx" "$argo_ns" "$OCP_ARGO_APP" "$broken_sha"
  wait_for_argo_broken "$ctx" "$argo_ns" "$OCP_ARGO_APP" 300

  header "SCC Rejection Events"
  kubectl --context "$ctx" get events -n "$demo_ns" \
    --field-selector reason=FailedCreate \
    --sort-by=.lastTimestamp 2>/dev/null | tail -15 || warn "No FailedCreate events yet — may still be propagating."

  ok "openshift stage complete."
  printf '\n\033[1mDemo opening state ready:\033[0m\n'
  printf '  LAST_GOOD_SHA=%s\n' "$last_good_sha"
  printf '  BROKEN_SHA=%s\n' "$broken_sha"
  printf '  Last-good chart: %s/charts/worker\n' "$extract_dir"
  printf '\nQualification commands for Track B:\n'
  printf '  B1 (should BLOCK): helm preflight upgrade \\\n'
  printf '       --from %s/charts/worker \\\n' "$extract_dir"
  printf '       --to   <local-broken-chart-path> \\\n'
  printf '       --release-name preflight-worker --namespace %s \\\n' "$demo_ns"
  printf '       --kube-version 1.37 \\\n'
  printf '       --policy-dir %s \\\n' "$(helm env HELM_PLUGINS)/helm-agent-preflight/policies/rego"
  printf '       --output-file %s/reports/b1.json || printf "Exit %%s\\n" $?\n' "$REPO_DIR"
}

openshift_deliver() {
  local ctx="$1" argo_ns="$2" demo_ns="$3" argo_app="$4" report="$5" fixed_sha="$6" candidate_dir="$7"

  header "openshift deliver"
  check_prerequisites
  check_context "$ctx"
  validate_pass_report "$report"
  # Chain: (1) PASS+COMPLETE, (2) local chart matches report hash, (3) local chart matches git SHA
  verify_report_matches_chart "$report" "$candidate_dir"
  verify_chart_content_matches_git "$candidate_dir" "$fixed_sha" "charts/worker"

  # Confirm application is not already at the fixed SHA (guard against accidental re-delivery)
  local current_revision
  current_revision=$(kubectl --context "$ctx" get application "$argo_app" -n "$argo_ns" \
    -o jsonpath='{.spec.source.targetRevision}' 2>/dev/null || echo "unknown")
  if [[ "$current_revision" == "$fixed_sha" ]]; then
    warn "Application is already targeting $fixed_sha. Proceeding anyway."
  fi

  argo_sync "$ctx" "$argo_ns" "$argo_app" "$fixed_sha"
  wait_for_argo_health "$ctx" "$argo_ns" "$argo_app" "Healthy" 600

  header "Pod Status"
  kubectl --context "$ctx" get pods -n "$demo_ns"

  header "Application Health"
  kubectl --context "$ctx" get application "$argo_app" -n "$argo_ns" \
    -o jsonpath='{.status.health}{"\n"}'

  ok "openshift deliver complete — Application is Healthy at $fixed_sha."
}

openshift_reset() {
  local ctx="$1" argo_ns="$2" argo_app="$3" broken_sha="$4" last_good_sha="${5:-}"
  local extract_dir="/tmp/preflight-demo/last-good"

  header "openshift reset"
  check_prerequisites
  check_context "$ctx"

  info "Restoring demo opening state: broken SHA $broken_sha"
  argo_sync "$ctx" "$argo_ns" "$argo_app" "$broken_sha"
  wait_for_argo_broken "$ctx" "$argo_ns" "$argo_app" 300

  info "Restoring charts/worker working tree to $broken_sha..."
  git -C "$REPO_DIR" checkout "$broken_sha" -- charts/worker/
  ok "charts/worker restored to $broken_sha."

  if [[ -n "$last_good_sha" ]]; then
    extract_git_chart "$last_good_sha" "charts/worker" "$extract_dir"
    ok "Last-good chart re-extracted at $extract_dir/charts/worker"
  elif [[ -d "$extract_dir/charts/worker" ]]; then
    ok "Last-good chart present at $extract_dir/charts/worker."
  else
    warn "Last-good chart not found at $extract_dir/charts/worker. Pass --last-good-sha to re-extract, or re-run openshift stage."
  fi

  ok "openshift reset complete — Application is Progressing at $broken_sha (SCC blocking Pods), working tree restored."
}

# ---------------------------------------------------------------------------
# CI / Tekton modes
# ---------------------------------------------------------------------------

# Wait for a TaskRun to complete, streaming its pod log.
# Returns the TaskRun's exit code (0=PASS, non-zero=BLOCK or error).
wait_for_taskrun() {
  local ctx="$1"
  local demo_ns="$2"
  local taskrun_name="$3"
  local timeout_s="${4:-300}"

  info "Waiting for TaskRun '$taskrun_name' to complete (timeout ${timeout_s}s)..."
  local elapsed=0
  local condition=""
  while [[ $elapsed -lt $timeout_s ]]; do
    condition=$(kubectl --context "$ctx" get taskrun "$taskrun_name" -n "$demo_ns" \
      -o jsonpath='{range .status.conditions[?(@.type=="Succeeded")]}{.status}/{.reason}{end}' \
      2>/dev/null || echo "")
    printf '  [%3ds] %s\n' "$elapsed" "${condition:-pending}"
    case "$condition" in
      True/Succeeded)   ok  "TaskRun '$taskrun_name' Succeeded.";  return 0 ;;
      False/*)          warn "TaskRun '$taskrun_name' Failed — ${condition#*/}"; return 1 ;;
    esac
    sleep "$POLL_INTERVAL"
    elapsed=$((elapsed + POLL_INTERVAL))
  done
  die "Timed out after ${timeout_s}s waiting for TaskRun '$taskrun_name'."
}

# Stream the logs from a TaskRun's pod.
stream_taskrun_logs() {
  local ctx="$1"
  local demo_ns="$2"
  local taskrun_name="$3"

  local pod_name=""
  local retries=0
  while [[ -z "$pod_name" && $retries -lt 30 ]]; do
    pod_name=$(kubectl --context "$ctx" get taskrun "$taskrun_name" -n "$demo_ns" \
      -o jsonpath='{.status.podName}' 2>/dev/null || echo "")
    [[ -n "$pod_name" ]] || { sleep 2; retries=$((retries + 1)); }
  done

  [[ -n "$pod_name" ]] || { warn "Could not find pod for TaskRun '$taskrun_name'"; return 0; }

  # Wait for the pod to be running/completed before streaming
  kubectl --context "$ctx" wait pod "$pod_name" -n "$demo_ns" \
    --for=condition=Initialized --timeout=120s &>/dev/null || true
  kubectl --context "$ctx" logs "$pod_name" -n "$demo_ns" \
    --all-containers --prefix 2>/dev/null || true
}

ci_run() {
  local ctx="$1"
  local demo_ns="$2"
  local policy_dir
  policy_dir="$(helm env HELM_PLUGINS)/helm-agent-preflight/policies/rego"

  header "ci run — Chart Release Qualification via Tekton"
  check_prerequisites
  check_context "$ctx"

  # Verify Tekton CRDs are present
  kubectl --context "$ctx" get crd taskruns.tekton.dev &>/dev/null \
    || die "Tekton CRDs not found. Run: bash scripts/setup-openshift-pipelines.sh --context $ctx"

  # Verify Task exists
  kubectl --context "$ctx" get task helm-preflight -n "$demo_ns" &>/dev/null \
    || die "Task 'helm-preflight' not found in '$demo_ns'. Run: bash scripts/setup-openshift-pipelines.sh --context $ctx"

  # --- Run 1: BLOCK — v1.4 → v1.5 (wildcard escalation) ---
  header "Run 1 — BLOCK: chart-release v1.4 → v1.5"
  info "This reproduces the GHSA-8rvj-mm4h-c258 scenario: v1.5 widens RBAC to wildcards."
  info "Expected: exit 2, verdict BLOCK, TaskRun FAILED (non-zero exit = gate working correctly)"
  printf '\n'

  local tr_block
  tr_block=$(kubectl --context "$ctx" create -f "$REPO_DIR/tekton/taskrun-block.yaml" \
    -o jsonpath='{.metadata.name}' 2>&1)
  ok "Created TaskRun: $tr_block"

  info "Streaming TaskRun logs..."
  printf '\n'
  stream_taskrun_logs "$ctx" "$demo_ns" "$tr_block" &
  local log_pid=$!

  wait_for_taskrun "$ctx" "$demo_ns" "$tr_block" 300 || true
  wait "$log_pid" 2>/dev/null || true

  printf '\n'
  local block_condition
  block_condition=$(kubectl --context "$ctx" get taskrun "$tr_block" -n "$demo_ns" \
    -o jsonpath='{range .status.conditions[?(@.type=="Succeeded")]}{.status}/{.reason}{end}' \
    2>/dev/null || echo "unknown")
  info "TaskRun result: $block_condition"
  if [[ "$block_condition" == "False/"* ]]; then
    ok "BLOCK gate is working — TaskRun failed as expected (exit 2 from helm preflight)."
  else
    warn "Unexpected result for BLOCK run: $block_condition"
  fi

  # --- Run 2: PASS — v1.4 → v1.4 (no change, no violations) ---
  header "Run 2 — PASS: chart-release v1.4 → v1.4"
  info "Same chart both sides — no diff, no new violations."
  info "Expected: exit 0, verdict PASS, TaskRun SUCCEEDED"
  printf '\n'

  local tr_pass
  tr_pass=$(kubectl --context "$ctx" create -f "$REPO_DIR/tekton/taskrun-pass.yaml" \
    -o jsonpath='{.metadata.name}' 2>&1)
  ok "Created TaskRun: $tr_pass"

  info "Streaming TaskRun logs..."
  printf '\n'
  stream_taskrun_logs "$ctx" "$demo_ns" "$tr_pass" &
  local log_pid2=$!

  wait_for_taskrun "$ctx" "$demo_ns" "$tr_pass" 300
  wait "$log_pid2" 2>/dev/null || true

  printf '\n'
  local pass_condition
  pass_condition=$(kubectl --context "$ctx" get taskrun "$tr_pass" -n "$demo_ns" \
    -o jsonpath='{range .status.conditions[?(@.type=="Succeeded")]}{.status}/{.reason}{end}' \
    2>/dev/null || echo "unknown")
  info "TaskRun result: $pass_condition"
  [[ "$pass_condition" == "True/Succeeded" ]] && \
    ok "PASS gate is working — TaskRun succeeded as expected."

  # --- Summary ---
  header "CI Run Summary"
  printf '  %-40s %-20s %s\n' "TaskRun" "Expected" "Actual"
  printf '  %-40s %-20s %s\n' "$tr_block" "Failed (BLOCK)" "$block_condition"
  printf '  %-40s %-20s %s\n' "$tr_pass"  "Succeeded (PASS)" "$pass_condition"
  printf '\n'
  printf 'Verify with:\n'
  printf '  oc --context %s get taskrun -n %s -l demo=helm-preflight\n' "$ctx" "$demo_ns"
  printf '  oc --context %s logs -n %s <taskrun-pod-name> --all-containers\n' "$ctx" "$demo_ns"
}

ci_reset() {
  local ctx="$1"
  local demo_ns="$2"

  header "ci reset"
  check_prerequisites
  check_context "$ctx"

  info "Deleting all demo TaskRuns in '$demo_ns'..."
  kubectl --context "$ctx" delete taskrun -n "$demo_ns" \
    -l demo=helm-preflight --ignore-not-found
  ok "ci reset complete — TaskRuns removed."
}

# ---------------------------------------------------------------------------
# Argument parsing
# ---------------------------------------------------------------------------
usage() {
  grep '^#   ' "${BASH_SOURCE[0]}" | sed 's/^# //'
  exit 1
}

[[ $# -ge 2 ]] || usage
PLATFORM="$1"; shift
MODE="$1"; shift

# Common flag parsing
CTX="" NS="" RELEASE="" REPORT="" CANDIDATE="" FIXED_SHA=""
LAST_GOOD_SHA="" BROKEN_SHA="" ARGO_NS="$OCP_ARGO_NS" DEMO_NS="$OCP_DEMO_NS"
ARGO_APP="$OCP_ARGO_APP" YES=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --context)        CTX="$2"; shift 2 ;;
    --namespace)      NS="$2"; shift 2 ;;
    --release)        RELEASE="$2"; shift 2 ;;
    --report)         REPORT="$2"; shift 2 ;;
    --candidate)      CANDIDATE="$2"; shift 2 ;;
    --fixed-sha)      FIXED_SHA="$2"; shift 2 ;;
    --last-good-sha)  LAST_GOOD_SHA="$2"; shift 2 ;;
    --broken-sha)     BROKEN_SHA="$2"; shift 2 ;;
    --argo-ns)        ARGO_NS="$2"; shift 2 ;;
    --demo-ns)        DEMO_NS="$2"; shift 2 ;;
    --argo-app)       ARGO_APP="$2"; shift 2 ;;
    --yes|-y)         YES=true; shift ;;
    *) die "Unknown flag: $1" ;;
  esac
done

[[ -n "$CTX" ]] || die "--context is required."

case "$PLATFORM" in
  kind)
    NS="${NS:-$KIND_NAMESPACE}"
    RELEASE="${RELEASE:-$KIND_RELEASE}"
    case "$MODE" in
      stage)   kind_stage   "$CTX" "$NS" "$RELEASE" ;;
      deliver)
        [[ -n "$REPORT" ]]    || die "--report is required for kind deliver."
        [[ -n "$CANDIDATE" ]] || die "--candidate is required for kind deliver."
        kind_deliver "$CTX" "$NS" "$RELEASE" "$REPORT" "$CANDIDATE"
        ;;
      reset)   kind_reset   "$CTX" "$NS" "$RELEASE" ;;
      *) die "Unknown mode '$MODE' for platform 'kind'. Use: stage|deliver|reset" ;;
    esac
    ;;
  openshift)
    case "$MODE" in
      stage)
        [[ -n "$LAST_GOOD_SHA" ]] || die "--last-good-sha is required for openshift stage."
        [[ -n "$BROKEN_SHA" ]]    || die "--broken-sha is required for openshift stage."
        openshift_stage "$CTX" "$ARGO_NS" "$DEMO_NS" "$LAST_GOOD_SHA" "$BROKEN_SHA"
        ;;
      deliver)
        [[ -n "$REPORT" ]]    || die "--report is required for openshift deliver."
        [[ -n "$FIXED_SHA" ]] || die "--fixed-sha is required for openshift deliver."
        [[ -n "$CANDIDATE" ]] || die "--candidate is required for openshift deliver."
        openshift_deliver "$CTX" "$ARGO_NS" "$DEMO_NS" "$ARGO_APP" "$REPORT" "$FIXED_SHA" "$CANDIDATE"
        ;;
      reset)
        [[ -n "$BROKEN_SHA" ]] || die "--broken-sha is required for openshift reset."
        openshift_reset "$CTX" "$ARGO_NS" "$ARGO_APP" "$BROKEN_SHA" "$LAST_GOOD_SHA"
        ;;
      *) die "Unknown mode '$MODE' for platform 'openshift'. Use: stage|deliver|reset" ;;
    esac
    ;;
  ci)
    case "$MODE" in
      run)   ci_run   "$CTX" "$DEMO_NS" ;;
      reset) ci_reset "$CTX" "$DEMO_NS" ;;
      *) die "Unknown mode '$MODE' for platform 'ci'. Use: run|reset" ;;
    esac
    ;;
  *) die "Unknown platform '$PLATFORM'. Use: kind|openshift|ci" ;;
esac
