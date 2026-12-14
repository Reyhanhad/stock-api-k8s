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
  telegram-secret  Prompt for Telegram bot credentials and create the Alertmanager Secret
  status       Show the Argo CD app, workloads, and persistent volumes
  grafana [port]       Port-forward Grafana to http://127.0.0.1:<port> (default 3000)
  prometheus [port]    Port-forward Prometheus to http://127.0.0.1:<port> (default 9090)
  alertmanager [port]  Port-forward Alertmanager to http://127.0.0.1:<port> (default 9093)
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
  telegram-secret)
    mkdir -p "$SECRET_DIR"
    chmod 700 "$SECRET_DIR"
    read -r -s -p "Telegram bot token (input hidden): " bot_token
    echo
    read -r -p "Telegram chat ID: " chat_id
    [[ "$bot_token" =~ ^[0-9]+:[A-Za-z0-9_-]+$ ]] || { echo "Bot token format is invalid." >&2; exit 1; }
    [[ "$chat_id" =~ ^-?[0-9]+$ ]] || { echo "Chat ID must be an integer." >&2; exit 1; }
    temp_dir="$(mktemp -d "$SECRET_DIR/alertmanager.XXXXXX")"
    trap 'rm -rf "$temp_dir"; unset bot_token' EXIT
    chmod 700 "$temp_dir"
    printf '%s' "$bot_token" > "$temp_dir/bot-token"
    sed "s/^        chat_id: 0$/        chat_id: $chat_id/" \
      "$ROOT_DIR/observability/config/alertmanager.yml" > "$temp_dir/alertmanager.yml"
    chmod 600 "$temp_dir/bot-token" "$temp_dir/alertmanager.yml"
    "${KUBECTL[@]}" create namespace "$NAMESPACE" --dry-run=client -o yaml | "${KUBECTL[@]}" apply -f -
    "${KUBECTL[@]}" -n "$NAMESPACE" create secret generic alertmanager-config \
      --from-file=alertmanager.yml="$temp_dir/alertmanager.yml" \
      --from-file=bot-token="$temp_dir/bot-token" --dry-run=client -o yaml | "${KUBECTL[@]}" apply -f -
    if "${KUBECTL[@]}" -n "$NAMESPACE" get deployment alertmanager >/dev/null 2>&1; then
      "${KUBECTL[@]}" -n "$NAMESPACE" rollout restart deployment/alertmanager
    fi
    unset bot_token
    echo "Telegram credentials are stored in Kubernetes Secret alertmanager-config; token was not printed."
    ;;
  status)
    "${KUBECTL[@]}" -n argocd get application stock-api-observability || true
    "${KUBECTL[@]}" -n "$NAMESPACE" get deployments,pods,services,pvc
    ;;
  grafana)
    local_port="${2:-3000}"
    [[ "$local_port" =~ ^[0-9]+$ ]] && ((local_port > 0 && local_port < 65536)) || { echo "Port must be between 1 and 65535." >&2; exit 2; }
    exec "${KUBECTL[@]}" -n "$NAMESPACE" port-forward service/grafana "$local_port:3000"
    ;;
  prometheus)
    local_port="${2:-9090}"
    [[ "$local_port" =~ ^[0-9]+$ ]] && ((local_port > 0 && local_port < 65536)) || { echo "Port must be between 1 and 65535." >&2; exit 2; }
    exec "${KUBECTL[@]}" -n "$NAMESPACE" port-forward service/prometheus "$local_port:9090"
    ;;
  alertmanager)
    local_port="${2:-9093}"
    [[ "$local_port" =~ ^[0-9]+$ ]] && ((local_port > 0 && local_port < 65536)) || { echo "Port must be between 1 and 65535." >&2; exit 2; }
    exec "${KUBECTL[@]}" -n "$NAMESPACE" port-forward service/alertmanager "$local_port:9093"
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
