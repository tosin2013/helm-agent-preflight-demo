#!/usr/bin/env bash
# apply-fix-worker.sh — applies the security fix to charts/worker/templates/deployment.yaml
# during Track B Step 5, replacing the broken privileged+hostPath spec with an
# SCC-compliant securityContext. Run from the repo root.
#
# Usage:
#   bash scripts/apply-fix-worker.sh
#
# What it does:
#   - Removes privileged: true from the container securityContext
#   - Removes the volumes: block (hostPath)
#   - Removes the volumeMounts: block referencing host-data
#   - Restores allowPrivilegeEscalation: false, capabilities drop ALL, seccompProfile
#   - Leaves DEMO_REVISION: "v2" and all other fields untouched
#   - Verifies the result renders with no privileged or hostPath

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
TARGET="$REPO_DIR/charts/worker/templates/deployment.yaml"

info()  { printf '\033[0;34m[INFO]\033[0m  %s\n' "$*"; }
ok()    { printf '\033[0;32m[OK]\033[0m    %s\n' "$*"; }
die()   { printf '\033[0;31m[ERROR]\033[0m %s\n' "$*" >&2; exit 1; }

[[ -f "$TARGET" ]] || die "deployment.yaml not found at $TARGET"

# Confirm the file is in the broken state before patching
if ! grep -q 'privileged: true' "$TARGET"; then
  ok "deployment.yaml does not contain 'privileged: true' — may already be fixed."
  helm template test charts/worker | grep -E 'privileged|hostPath' && \
    die "Found privileged/hostPath in rendered output despite no source match — investigate manually." || \
    ok "Rendered template is clean. No action needed."
  exit 0
fi

info "Applying security fix to $TARGET..."

python3 - "$TARGET" <<'PYEOF'
import sys, re

path = sys.argv[1]
with open(path) as f:
    text = f.read()

# Replace the broken securityContext + volumeMounts + volumes block
broken = r"""          securityContext:
            privileged: true
          volumeMounts:
            - name: host-data
              mountPath: /host-data
      volumes:
        - name: host-data
          hostPath:
            path: /tmp/demo-data"""

fixed = """          securityContext:
            allowPrivilegeEscalation: false
            capabilities:
              drop: ["ALL"]
            seccompProfile:
              type: RuntimeDefault"""

if broken not in text:
    print("ERROR: expected broken pattern not found — has the file already been edited?", file=sys.stderr)
    sys.exit(1)

result = text.replace(broken, fixed)
with open(path, 'w') as f:
    f.write(result)

print("Patch applied.")
PYEOF

ok "deployment.yaml patched."

info "Verifying rendered template contains no privileged or hostPath..."
OUTPUT=$(helm template test "$REPO_DIR/charts/worker" | grep -E 'privileged|hostPath' || true)
if [[ -n "$OUTPUT" ]]; then
  die "Still found privileged/hostPath in rendered output:\n$OUTPUT"
fi
ok "Rendered template is clean — no privileged or hostPath."

printf '\nNext: run the B2 qualification to confirm PASS, then commit and push:\n'
printf '  git add charts/worker/\n'
printf '  git commit -m "fix: remove privileged and hostPath from worker v2"\n'
printf '  git push origin main\n'
printf '  export FIXED_SHA=$(git rev-parse HEAD)\n'
