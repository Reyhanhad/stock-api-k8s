#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
NAMESPACE="${K8S_NAMESPACE:-stock-api-helm}"
RELEASE="${HELM_RELEASE:-stock-api}"
BACKUP_JOB="${RELEASE}-backup"
BACKUP_PVC="${RELEASE}-backups"
SECRET_NAME="${POSTGRES_SECRET_NAME:-postgres-auth}"
SECRET_KEY="${POSTGRES_SECRET_KEY:-POSTGRES_PASSWORD}"
BACKUP_IMAGE="postgres:17.11-alpine"

if command -v microk8s >/dev/null 2>&1; then
  KUBECTL=(microk8s kubectl)
else
  KUBECTL=(kubectl)
fi

usage() {
  cat <<'EOF'
Usage: bash scripts/backup.sh <status|run|restore-test [latest|filename]>

Commands:
  status        Show backup PVC, schedule, and recent Jobs
  run           Start a one-off backup using the scheduled CronJob template
  restore-test  Restore the newest backup into a temporary PostgreSQL database
                Optional filename: stockdb-YYYYMMDDTHHMMSSZ.dump
EOF
}

wait_for_job() {
  local job_name="$1"
  if ! "${KUBECTL[@]}" -n "$NAMESPACE" wait --for=condition=complete "job/$job_name" --timeout=30m; then
    "${KUBECTL[@]}" -n "$NAMESPACE" logs "job/$job_name" || true
    exit 1
  fi
  "${KUBECTL[@]}" -n "$NAMESPACE" logs "job/$job_name"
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
  *) usage; exit 2 ;;
esac
