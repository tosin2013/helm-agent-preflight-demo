#!/usr/bin/env bash
# env-openshift.sh — source this file to set all environment variables required
# for walkthrough-openshift.adoc and walkthrough-ci.adoc before running any
# Track B or Track CI step.
#
# Usage:
#   source scripts/env-openshift.sh
#
# Required overrides (set before sourcing or you will be prompted):
#   OCP_CONTEXT  — kubectl context for the OCP cluster
#
# Optional overrides:
#   DEMO_NS       — demo namespace         (default: preflight-gitops-demo)
#   ARGO_NS       — ArgoCD namespace       (default: openshift-gitops)
#   RELEASE       — Helm release name      (default: preflight-worker)
#   KUBE_VERSION  — offline render version (default: 1.37)
#   LAST_GOOD_SHA — last-good git SHA      (default: c6b90e3)
#   BROKEN_SHA    — broken git SHA         (default: 1a53494)

export SKILL="$(helm env HELM_PLUGINS)/helm-agent-preflight/skills/helm-preflight/SKILL.md"
export POLICY_DIR="$(helm env HELM_PLUGINS)/helm-agent-preflight/policies/rego"
export DEMO_NS="${DEMO_NS:-preflight-gitops-demo}"
export ARGO_NS="${ARGO_NS:-openshift-gitops}"
# A combined session may already have exported Track A's release name.
if [[ -z "${RELEASE:-}" || "${RELEASE}" == "preflight-kind" ]]; then
  export RELEASE="preflight-worker"
fi
export KUBE_VERSION="${KUBE_VERSION:-1.37}"
export LAST_GOOD_SHA="${LAST_GOOD_SHA:-c6b90e3}"
export BROKEN_SHA="${BROKEN_SHA:-1a53494}"

# Prompt for OCP_CONTEXT if not set
if [[ -z "${OCP_CONTEXT:-}" ]]; then
  echo "Available kubectl contexts:"
  kubectl config get-contexts --no-headers | awk '{print "  "$2}'
  echo ""
  read -r -p "Enter OCP_CONTEXT (copy from above): " OCP_CONTEXT
fi
export OCP_CONTEXT

echo "Track B/CI — OpenShift environment variables set:"
echo "  SKILL        = $SKILL"
echo "  POLICY_DIR   = $POLICY_DIR"
echo "  OCP_CONTEXT  = $OCP_CONTEXT"
echo "  DEMO_NS      = $DEMO_NS"
echo "  ARGO_NS      = $ARGO_NS"
echo "  RELEASE      = $RELEASE"
echo "  KUBE_VERSION = $KUBE_VERSION"
echo "  LAST_GOOD_SHA= $LAST_GOOD_SHA"
echo "  BROKEN_SHA   = $BROKEN_SHA"
echo ""

# Verify prerequisites are reachable
FAIL=0
[[ -f "$SKILL" ]]      || { echo "ERROR: SKILL not found — is the helm-agent-preflight plugin installed?"; FAIL=1; }
[[ -d "$POLICY_DIR" ]] || { echo "ERROR: POLICY_DIR not found — is the helm-agent-preflight plugin installed?"; FAIL=1; }
kubectl --context "$OCP_CONTEXT" cluster-info &>/dev/null \
  || { echo "ERROR: cannot reach OCP cluster — check oc login and OCP_CONTEXT"; FAIL=1; }
kubectl --context "$OCP_CONTEXT" get namespace "$ARGO_NS" &>/dev/null \
  || { echo "ERROR: namespace '$ARGO_NS' not found — run scripts/setup-openshift-gitops.sh first"; FAIL=1; }

[[ $FAIL -eq 0 ]] && echo "Prerequisites OK — ready to run Track B / CI steps." \
                  || echo "Fix the errors above before continuing."
