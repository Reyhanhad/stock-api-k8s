#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
NAMESPACE="stock-api-gitops"
ROOT_APP_MANIFEST="$ROOT_DIR/gitops/root/application.yaml"
SECRET_FILE="$ROOT_DIR/.secrets/postgres-password"
API_WRITE_KEY_FILE="$ROOT_DIR/.secrets/api-write-key"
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
  bootstrap   Create the namespace Secret and register the root Argo CD Application
  status      Show Argo CD sync/health and the isolated Stock API resources
  drift-demo  Scale to two replicas; Argo CD should restore the Git value of one
EOF
}

case "${1:-}" in
  bootstrap)
    [[ -s "$SECRET_FILE" ]] || {
      echo "Missing .secrets/postgres-password. Run 'bash scripts/k8s.sh secret' first." >&2
      exit 1
    }
    [[ -s "$API_WRITE_KEY_FILE" ]] || {
      echo "Missing .secrets/api-write-key. Run 'bash scripts/k8s.sh write-secret' first." >&2
      exit 1
    }
    "${KUBECTL[@]}" create namespace "$NAMESPACE" --dry-run=client -o yaml | "${KUBECTL[@]}" apply -f -
    "${KUBECTL[@]}" -n "$NAMESPACE" create secret generic postgres-auth \
      --from-file=POSTGRES_PASSWORD="$SECRET_FILE" \
      --dry-run=client -o yaml | "${KUBECTL[@]}" apply -f -
    "${KUBECTL[@]}" -n "$NAMESPACE" create secret generic stock-api-write-auth \
      --from-file=API_WRITE_KEY="$API_WRITE_KEY_FILE" \
      --dry-run=client -o yaml | "${KUBECTL[@]}" apply -f -
    "${KUBECTL[@]}" apply -f "$ROOT_APP_MANIFEST"
    echo "Root Argo CD Application registered. It manages the Stock API Application from Git."
    echo "Follow it with 'bash scripts/gitops.sh status'."
    ;;
  status)
    "${KUBECTL[@]}" -n argocd get application stock-api-root stock-api-gitops -o wide
    "${KUBECTL[@]}" -n "$NAMESPACE" get deployments,pods,services -o wide
    ;;
  drift-demo)
    "${KUBECTL[@]}" -n "$NAMESPACE" scale deployment/stock-api-gitops --replicas=2
    echo "Argo CD self-heal should restore the Git-declared replica count of 1."
    ;;
  *) usage; exit 2 ;;
esac
