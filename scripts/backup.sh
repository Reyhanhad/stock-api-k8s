#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
NAMESPACE="${K8S_NAMESPACE:-stock-api-helm}"
RELEASE="${HELM_RELEASE:-stock-api}"
BACKUP_JOB="${RELEASE}-backup"
BACKUP_PVC="${RELEASE}-backups"
SECRET_NAME="${POSTGRES_SECRET_NAME:-postgres-auth}"
SECRET_KEY="${POSTGRES_SECRET_KEY:-POSTGRES_PASSWORD}"
REMOTE_SECRET_NAME="${REMOTE_BACKUP_SECRET_NAME:-stock-api-backup-remote}"
SECRET_DIR="$ROOT_DIR/.secrets"
BACKUP_IMAGE="postgres:17.11-alpine"

if command -v microk8s >/dev/null 2>&1; then
  KUBECTL=(microk8s kubectl)
else
  KUBECTL=(kubectl)
fi

usage() {
  cat <<'EOF'
Usage: bash scripts/backup.sh <status|run|restore-test [latest|filename]|remote-restore-test [latest|filename]|remote-secret>

Commands:
  status        Show backup PVC, schedule, and recent Jobs
  run           Start a one-off backup using the scheduled CronJob template
  restore-test  Restore the newest backup into a temporary PostgreSQL database
                Optional filename: stockdb-YYYYMMDDTHHMMSSZ.dump
  remote-restore-test
                Download a backup from object storage, verify it, and restore it
                Optional filename: stockdb-YYYYMMDDTHHMMSSZ.dump
  remote-secret Securely enter S3-compatible credentials into a Kubernetes Secret
EOF
}

wait_for_job() {
  local job_name="$1"
  if ! "${KUBECTL[@]}" -n "$NAMESPACE" wait --for=condition=complete "job/$job_name" --timeout=30m; then
    "${KUBECTL[@]}" -n "$NAMESPACE" logs --all-containers "job/$job_name" || true
    exit 1
  fi
  if ! "${KUBECTL[@]}" -n "$NAMESPACE" logs --all-containers "job/$job_name"; then
    echo "Job completed successfully, but its logs could not be fetched from the node." >&2
  fi
}

write_remote_secret() {
  mkdir -p "$SECRET_DIR"
  chmod 700 "$SECRET_DIR"
  local access_key_id secret_access_key secret_file
  read -r -s -p "S3 access key ID (input hidden): " access_key_id
  echo
  read -r -s -p "S3 secret access key (input hidden): " secret_access_key
  echo
  if [[ -z "$access_key_id" || -z "$secret_access_key" ]]; then
    unset access_key_id secret_access_key
    echo "Both S3 credentials are required." >&2
    return 2
  fi
  umask 077
  secret_file="$(mktemp "$SECRET_DIR/backup-remote.XXXXXX")"
  trap 'rm -f -- "$secret_file"' EXIT
  printf 'ACCESS_KEY_ID=%s\nSECRET_ACCESS_KEY=%s\n' "$access_key_id" "$secret_access_key" > "$secret_file"
  unset access_key_id secret_access_key
  "${KUBECTL[@]}" create namespace "$NAMESPACE" --dry-run=client -o yaml | "${KUBECTL[@]}" apply -f -
  "${KUBECTL[@]}" -n "$NAMESPACE" create secret generic "$REMOTE_SECRET_NAME" \
    --from-env-file="$secret_file" --dry-run=client -o yaml | "${KUBECTL[@]}" apply -f -
  rm -f -- "$secret_file"
  trap - EXIT
  echo "S3 credentials stored in Kubernetes Secret $REMOTE_SECRET_NAME; values were not printed or retained locally."
}

case "${1:-}" in
  status)
    "${KUBECTL[@]}" -n "$NAMESPACE" get cronjob "$BACKUP_JOB"
    "${KUBECTL[@]}" -n "$NAMESPACE" get pvc "$BACKUP_PVC"
    "${KUBECTL[@]}" -n "$NAMESPACE" get jobs --sort-by=.metadata.creationTimestamp
    ;;
  run)
    job_name="${BACKUP_JOB}-manual-$(date -u +%Y%m%d%H%M%S)"
    "${KUBECTL[@]}" -n "$NAMESPACE" create job "$job_name" --from="cronjob/$BACKUP_JOB"
    wait_for_job "$job_name"
    ;;
  restore-test)
    backup_file="${2:-latest}"
    if [[ "$backup_file" != latest && ! "$backup_file" =~ ^stockdb-[0-9]{8}T[0-9]{6}Z\.dump$ ]]; then
      echo "Invalid backup filename. Use latest or stockdb-YYYYMMDDTHHMMSSZ.dump." >&2
      exit 2
    fi
    job_name="${RELEASE}-restore-test-$(date -u +%Y%m%d%H%M%S)"
    sed \
      -e "s/__JOB_NAME__/${job_name}/g" \
      -e "s/__NAMESPACE__/${NAMESPACE}/g" \
      -e "s/__BACKUP_FILE__/${backup_file}/g" \
      -e "s/__BACKUP_PVC__/${BACKUP_PVC}/g" \
      -e "s/__SECRET_NAME__/${SECRET_NAME}/g" \
      -e "s/__SECRET_KEY__/${SECRET_KEY}/g" \
      "$ROOT_DIR/manifests/backup-restore-test-job.yaml.tpl" | "${KUBECTL[@]}" apply -f -
    wait_for_job "$job_name"
    ;;
  remote-restore-test)
    backup_file="${2:-latest}"
    if [[ "$backup_file" != latest && ! "$backup_file" =~ ^stockdb-[0-9]{8}T[0-9]{6}Z\.dump$ ]]; then
      echo "Invalid backup filename. Use latest or stockdb-YYYYMMDDTHHMMSSZ.dump." >&2
      exit 2
    fi
    cronjob_jsonpath() {
      local field="$1"
      "${KUBECTL[@]}" -n "$NAMESPACE" get cronjob "$BACKUP_JOB" -o "jsonpath={.spec.jobTemplate.spec.template.spec.containers[?(@.name=='offsite-upload')].env[?(@.name=='$field')].value}"
    }
    remote_provider="$(cronjob_jsonpath RCLONE_CONFIG_OFFSITE_PROVIDER)"
    remote_endpoint="$(cronjob_jsonpath RCLONE_CONFIG_OFFSITE_ENDPOINT)"
    remote_region="$(cronjob_jsonpath RCLONE_CONFIG_OFFSITE_REGION)"
    remote_bucket="$(cronjob_jsonpath BUCKET)"
    remote_prefix="$(cronjob_jsonpath PREFIX)"
    if [[ -z "$remote_provider" || -z "$remote_bucket" ]]; then
      echo "The deployed backup CronJob has no enabled offsite configuration." >&2
      exit 2
    fi
    escape_sed_replacement() { printf '%s' "$1" | sed 's/[&|\\]/\\&/g'; }
    job_name="${RELEASE}-remote-restore-test-$(date -u +%Y%m%d%H%M%S)"
    sed \
      -e "s|__JOB_NAME__|$(escape_sed_replacement "$job_name")|g" \
      -e "s|__NAMESPACE__|$(escape_sed_replacement "$NAMESPACE")|g" \
      -e "s|__BACKUP_FILE__|$(escape_sed_replacement "$backup_file")|g" \
      -e "s|__SECRET_NAME__|$(escape_sed_replacement "$REMOTE_SECRET_NAME")|g" \
      -e "s|__POSTGRES_SECRET_NAME__|$(escape_sed_replacement "$SECRET_NAME")|g" \
      -e "s|__POSTGRES_SECRET_KEY__|$(escape_sed_replacement "$SECRET_KEY")|g" \
      -e "s|__REMOTE_PROVIDER__|$(escape_sed_replacement "$remote_provider")|g" \
      -e "s|__REMOTE_ENDPOINT__|$(escape_sed_replacement "$remote_endpoint")|g" \
      -e "s|__REMOTE_REGION__|$(escape_sed_replacement "$remote_region")|g" \
      -e "s|__REMOTE_BUCKET__|$(escape_sed_replacement "$remote_bucket")|g" \
      -e "s|__REMOTE_PREFIX__|$(escape_sed_replacement "$remote_prefix")|g" \
      "$ROOT_DIR/manifests/remote-backup-restore-test-job.yaml.tpl" | "${KUBECTL[@]}" apply -f -
    wait_for_job "$job_name"
    ;;
  remote-secret)
    write_remote_secret
    ;;
  *) usage; exit 2 ;;
esac
