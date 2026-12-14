#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SECRET_DIR="$ROOT_DIR/.secrets"
PASSWORD_FILE="$SECRET_DIR/grafana-admin-password"
NAMESPACE="observability"
KUBECTL=(microk8s kubectl)

usage() {
  cat <<'EOF'
Usage: bash scripts/observability.sh <command>

Commands:
  secret       Create the local Grafana password and Kubernetes Secret
  rotate-password  Generate a fresh password, update the Secret, and restart Grafana
  status       Show the Argo CD app, workloads, and persistent volumes
  grafana      Port-forward Grafana to http://127.0.0.1:3000
  prometheus   Port-forward Prometheus to http://127.0.0.1:9090
  password     Print the local Grafana admin password
EOF
}

reset_grafana_password() {
  if "${KUBECTL[@]}" -n "$NAMESPACE" get deployment grafana >/dev/null 2>&1; then
    "${KUBECTL[@]}" -n "$NAMESPACE" rollout restart deployment/grafana
    "${KUBECTL[@]}" -n "$NAMESPACE" rollout status deployment/grafana --timeout=120s
    "${KUBECTL[@]}" -n "$NAMESPACE" get secret grafana-admin \
      -o jsonpath='{.data.admin-password}' | base64 -d | \
      "${KUBECTL[@]}" -n "$NAMESPACE" exec -i deployment/grafana -- \
        grafana cli admin reset-admin-password --password-from-stdin >/dev/null
    echo "Grafana admin password and stored account password have been updated."
  fi
}

command="${1:-}"
case "$command" in
  secret)
    command -v openssl >/dev/null || { echo "openssl is required" >&2; exit 1; }
    mkdir -p "$SECRET_DIR"
    chmod 700 "$SECRET_DIR"
    if [[ ! -s "$PASSWORD_FILE" ]]; then
      umask 077
      openssl rand -hex 32 | tr -d '\r\n' > "$PASSWORD_FILE"
    fi
    tr -d '\r\n' < "$PASSWORD_FILE" > "$PASSWORD_FILE.normalized"
    mv "$PASSWORD_FILE.normalized" "$PASSWORD_FILE"
    chmod 600 "$PASSWORD_FILE"
    "${KUBECTL[@]}" create namespace "$NAMESPACE" --dry-run=client -o yaml | "${KUBECTL[@]}" apply -f -
    "${KUBECTL[@]}" -n "$NAMESPACE" create secret generic grafana-admin \
      --from-file=admin-password="$PASSWORD_FILE" --dry-run=client -o yaml | "${KUBECTL[@]}" apply -f -
    reset_grafana_password
    echo "Grafana admin username: admin"
    echo "Password saved locally at .secrets/grafana-admin-password (ignored by Git)."
    ;;
  rotate-password)
    command -v openssl >/dev/null || { echo "openssl is required" >&2; exit 1; }
    mkdir -p "$SECRET_DIR"
    chmod 700 "$SECRET_DIR"
    umask 077
    openssl rand -hex 32 | tr -d '\r\n' > "$PASSWORD_FILE"
    "${KUBECTL[@]}" -n "$NAMESPACE" create secret generic grafana-admin \
      --from-file=admin-password="$PASSWORD_FILE" --dry-run=client -o yaml | "${KUBECTL[@]}" apply -f -
    reset_grafana_password
    echo "Grafana admin username: admin"
    echo "A fresh password was saved locally at .secrets/grafana-admin-password (ignored by Git)."
    ;;
  status)
    "${KUBECTL[@]}" -n argocd get application stock-api-observability || true
    "${KUBECTL[@]}" -n "$NAMESPACE" get deployments,pods,services,pvc
    ;;
  grafana)
    exec "${KUBECTL[@]}" -n "$NAMESPACE" port-forward service/grafana 3000:3000
    ;;
  prometheus)
    exec "${KUBECTL[@]}" -n "$NAMESPACE" port-forward service/prometheus 9090:9090
    ;;
  password)
    [[ -s "$PASSWORD_FILE" ]] || { echo "Run 'bash scripts/observability.sh secret' first." >&2; exit 1; }
    cat "$PASSWORD_FILE"
    ;;
  *)
    usage
    exit 2
    ;;
esac
