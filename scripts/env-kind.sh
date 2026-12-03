#!/usr/bin/env bash
# env-kind.sh — source this file to set all environment variables required
# for walkthrough-kind.adoc before running any Track A step.
#
# Usage:
#   source scripts/env-kind.sh
#
# Optional overrides (set before sourcing):
#   KUBECONTEXT  — kind context name  (default: kind-preflight-demo)
#   RELEASE      — Helm release name  (default: preflight-kind)
#   NAMESPACE    — target namespace   (default: preflight-kind)
#   KUBE_VERSION — offline render version (default: 1.37)

export SKILL="$(helm env HELM_PLUGINS)/helm-agent-preflight/skills/helm-preflight/SKILL.md"
export POLICY_DIR="$(helm env HELM_PLUGINS)/helm-agent-preflight/policies/rego"
export KUBECONTEXT="${KUBECONTEXT:-kind-preflight-demo}"
# A combined session may already have exported Track B's release name.
if [[ -z "${RELEASE:-}" || "${RELEASE}" == "preflight-worker" ]]; then
  export RELEASE="preflight-kind"
fi
export NAMESPACE="${NAMESPACE:-preflight-kind}"
export KUBE_VERSION="${KUBE_VERSION:-1.37}"

echo "Track A — kind environment variables set:"
echo "  SKILL        = $SKILL"
echo "  POLICY_DIR   = $POLICY_DIR"
echo "  KUBECONTEXT  = $KUBECONTEXT"
echo "  RELEASE      = $RELEASE"
echo "  NAMESPACE    = $NAMESPACE"
echo "  KUBE_VERSION = $KUBE_VERSION"
echo ""

# Verify prerequisites are reachable
FAIL=0
[[ -f "$SKILL" ]]      || { echo "ERROR: SKILL not found — is the helm-agent-preflight plugin installed?"; FAIL=1; }
[[ -d "$POLICY_DIR" ]] || { echo "ERROR: POLICY_DIR not found — is the helm-agent-preflight plugin installed?"; FAIL=1; }
kubectl config get-contexts "$KUBECONTEXT" &>/dev/null \
  || { echo "ERROR: kubectl context '$KUBECONTEXT' not found — is the kind cluster running?"; FAIL=1; }

[[ $FAIL -eq 0 ]] && echo "Prerequisites OK — ready to run Track A steps." \
                  || echo "Fix the errors above before continuing."
