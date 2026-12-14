#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
NAMESPACE="stock-api-gitops"
APP_MANIFEST="$ROOT_DIR/gitops/stock-api/application.yaml"
SECRET_FILE="$ROOT_DIR/.secrets/postgres-password"
if command -v microk8s >/dev/null 2>&1; then
  KUBECTL=(microk8s kubectl)
elif [[ -x /var/lib/snapd/snap/bin/microk8s ]]; then
  KUBECTL=(/var/lib/snapd/snap/bin/microk8s kubectl)
else
  echo "MicroK8s command not found. Install MicroK8s or add its snap bin directory to PATH." >&2
  exit 1
fi

usage() {
  cat <<'EOF'
Usage: bash scripts/gitops.sh <bootstrap|status|drift-demo>

Commands:
  bootstrap   Create the namespace Secret and register the Argo CD Application
  status      Show Argo CD sync/health and the isolated Stock API resources
  drift-demo  Add a harmless label to the Deployment; Argo CD should remove it
EOF
}

case "${1:-}" in
  bootstrap)
    [[ -s "$SECRET_FILE" ]] || {
      echo "Missing .secrets/postgres-password. Run 'bash scripts/k8s.sh secret' first." >&2
      exit 1
    }
    "${KUBECTL[@]}" create namespace "$NAMESPACE" --dry-run=client -o yaml | "${KUBECTL[@]}" apply -f -
    "${KUBECTL[@]}" -n "$NAMESPACE" create secret generic postgres-auth \
      --from-file=POSTGRES_PASSWORD="$SECRET_FILE" \
      --dry-run=client -o yaml | "${KUBECTL[@]}" apply -f -
    "${KUBECTL[@]}" apply -f "$APP_MANIFEST"
    echo "Argo CD Application registered. Follow it with 'bash scripts/gitops.sh status'."
    ;;
  status)
    "${KUBECTL[@]}" -n argocd get application stock-api-gitops -o wide
    "${KUBECTL[@]}" -n "$NAMESPACE" get deployments,pods,services -o wide
    ;;
  drift-demo)
    "${KUBECTL[@]}" -n "$NAMESPACE" label deployment/stock-api-gitops \
      gitops-demo-drift=temporary --overwrite
    echo "Argo CD self-heal should remove the temporary label within its reconciliation interval."
    ;;
  *) usage; exit 2 ;;
esac
