#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CHART_DIR="$ROOT_DIR/helm/stock-api"
NAMESPACE="${K8S_NAMESPACE:-stock-api-helm}"
RELEASE="${HELM_RELEASE:-stock-api}"
VALUES_FILE="${K8S_VALUES_FILE:-$ROOT_DIR/values.local.yaml}"
SECRET_DIR="$ROOT_DIR/.secrets"
SECRET_FILE="$SECRET_DIR/postgres-password"

if command -v microk8s >/dev/null 2>&1; then
  KUBECTL=(microk8s kubectl)
  HELM=(microk8s helm3)
else
  KUBECTL=(kubectl)
  HELM=(helm)
fi

usage() {
  cat <<'EOF'
Usage: bash scripts/k8s.sh <secret|lint|install|status|logs|smoke|uninstall>

Commands:
  secret     Create a local database password and Kubernetes Secret
  lint       Lint the chart and render Kubernetes manifests
  install    Install or upgrade the release in the local lab cluster
  status     Show the lab workloads, services, and persistent volume claims
  logs       Follow the API pod logs
  smoke      Port-forward the API and check its health endpoint
  uninstall  Remove the Helm release (PVC is retained by default)
EOF
}

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || { echo "Required command not found: $1" >&2; exit 1; }
}

create_secret() {
  require_cmd openssl
  mkdir -p "$SECRET_DIR"
  chmod 700 "$SECRET_DIR"
  if [[ ! -s "$SECRET_FILE" ]]; then
    openssl rand -base64 36 | tr -d '\n' > "$SECRET_FILE"
    chmod 600 "$SECRET_FILE"
    echo "Generated local password at .secrets/postgres-password"
  else
    chmod 600 "$SECRET_FILE"
    echo "Using existing local password at .secrets/postgres-password"
  fi
  "${KUBECTL[@]}" create namespace "$NAMESPACE" --dry-run=client -o yaml | "${KUBECTL[@]}" apply -f -
  "${KUBECTL[@]}" -n "$NAMESPACE" create secret generic postgres-auth \
    --from-file=POSTGRES_PASSWORD="$SECRET_FILE" \
    --dry-run=client -o yaml | "${KUBECTL[@]}" apply -f -
}

case "${1:-}" in
  secret)
    require_cmd microk8s
    create_secret
    ;;
  lint)
    require_cmd microk8s
    "${HELM[@]}" lint "$CHART_DIR" --strict
    "${HELM[@]}" template "$RELEASE" "$CHART_DIR" --namespace "$NAMESPACE" -f "$VALUES_FILE" >/dev/null
    echo "Helm lint and template rendering passed."
    ;;
  install)
    require_cmd microk8s
    [[ -s "$SECRET_FILE" ]] || { echo "Run 'bash scripts/k8s.sh secret' first." >&2; exit 1; }
    create_secret
    "${HELM[@]}" upgrade --install "$RELEASE" "$CHART_DIR" --namespace "$NAMESPACE" --create-namespace -f "$VALUES_FILE" --wait --timeout 5m
    ;;
  status)
    require_cmd microk8s
    "${KUBECTL[@]}" -n "$NAMESPACE" get deployments,statefulsets,pods,services,pvc -o wide
    ;;
  logs)
    require_cmd microk8s
    "${KUBECTL[@]}" -n "$NAMESPACE" logs -f "deployment/$RELEASE"
    ;;
  smoke)
    require_cmd microk8s
    "${KUBECTL[@]}" -n "$NAMESPACE" rollout status "deployment/$RELEASE" --timeout=120s
    READY_REPLICAS=$("${KUBECTL[@]}" -n "$NAMESPACE" get "deployment/$RELEASE" -o jsonpath='{.status.readyReplicas}')
    ENDPOINT_IP=$("${KUBECTL[@]}" -n "$NAMESPACE" get endpointslices.discovery.k8s.io \
      -l "kubernetes.io/service-name=$RELEASE" -o jsonpath='{.items[0].endpoints[0].addresses[0]}')
    [[ "$READY_REPLICAS" =~ ^[1-9][0-9]*$ ]] || { echo "No API replicas are Ready." >&2; exit 1; }
    [[ -n "$ENDPOINT_IP" ]] || { echo "The API Service has no ready endpoints." >&2; exit 1; }
    echo "API Ready: $READY_REPLICAS replica(s); Service endpoint: $ENDPOINT_IP"
    ;;
  uninstall)
    require_cmd microk8s
    "${HELM[@]}" uninstall "$RELEASE" --namespace "$NAMESPACE"
    echo "Helm release removed. PVC/DB data is retained; delete it only when you intend to erase it."
    ;;
  *) usage; exit 2 ;;
esac
