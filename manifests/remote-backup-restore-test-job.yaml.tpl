apiVersion: batch/v1
kind: Job
metadata:
  name: __JOB_NAME__
  namespace: __NAMESPACE__
  labels:
    app.kubernetes.io/name: stock-api-remote-backup-restore-test
    app.kubernetes.io/part-of: stock-api
spec:
  backoffLimit: 0
  activeDeadlineSeconds: 1800
  ttlSecondsAfterFinished: 3600
  template:
    metadata:
      labels:
        app.kubernetes.io/name: stock-api-remote-backup-restore-test
    spec:
      restartPolicy: Never
      automountServiceAccountToken: false
      securityContext:
        runAsNonRoot: true
        runAsUser: 70
        runAsGroup: 70
        fsGroup: 70
        seccompProfile:
          type: RuntimeDefault
      initContainers:
        - name: download-backup
          image: rclone/rclone:1.76.1
          imagePullPolicy: IfNotPresent
          command: ["/bin/sh", "-ec"]
          args:
            - |
              destination="offsite:${BUCKET}/${PREFIX}"
              if [ "$BACKUP_FILE" = latest ]; then
                files="$(rclone lsf "$destination" --files-only | grep -E '^stockdb-[0-9]{8}T[0-9]{6}Z\.dump$' | sort)"
                [ -n "$files" ] || { echo "No PostgreSQL backups found in remote storage" >&2; exit 1; }
                BACKUP_FILE="$(printf '%s\n' "$files" | tail -n 1)"
              fi
              case "$BACKUP_FILE" in
                stockdb-*.dump) ;;
                *) echo "Invalid backup filename" >&2; exit 1 ;;
              esac
              rclone copyto "$destination/$BACKUP_FILE" "/restore/$BACKUP_FILE"
              rclone copyto "$destination/$BACKUP_FILE.sha256" "/restore/$BACKUP_FILE.sha256"
              sed 's#  /backups/#  /restore/#' "/restore/$BACKUP_FILE.sha256" > "/restore/$BACKUP_FILE.sha256.tmp"
              mv "/restore/$BACKUP_FILE.sha256.tmp" "/restore/$BACKUP_FILE.sha256"
              printf '%s\n' "$BACKUP_FILE" > /restore/selected-backup
              echo "Downloaded remote backup: $BACKUP_FILE"
          env:
            - name: HOME
              value: /tmp
            - name: BACKUP_FILE
              value: __BACKUP_FILE__
            - name: RCLONE_CONFIG_OFFSITE_TYPE
              value: s3
            - name: RCLONE_CONFIG_OFFSITE_PROVIDER
              value: __REMOTE_PROVIDER__
            - name: RCLONE_CONFIG_OFFSITE_ENDPOINT
              value: __REMOTE_ENDPOINT__
            - name: RCLONE_CONFIG_OFFSITE_REGION
              value: __REMOTE_REGION__
            - name: BUCKET
              value: __REMOTE_BUCKET__
            - name: PREFIX
              value: __REMOTE_PREFIX__
            - name: RCLONE_CONFIG_OFFSITE_ACCESS_KEY_ID
              valueFrom:
                secretKeyRef:
                  name: __SECRET_NAME__
                  key: ACCESS_KEY_ID
            - name: RCLONE_CONFIG_OFFSITE_SECRET_ACCESS_KEY
              valueFrom:
                secretKeyRef:
                  name: __SECRET_NAME__
                  key: SECRET_ACCESS_KEY
          securityContext:
            allowPrivilegeEscalation: false
            readOnlyRootFilesystem: true
            capabilities:
              drop: [ALL]
          resources:
            requests:
              cpu: 50m
              memory: 64Mi
            limits:
              cpu: 250m
              memory: 256Mi
          volumeMounts:
            - name: restore
              mountPath: /restore
            - name: tmp
              mountPath: /tmp
      containers:
        - name: restore-test
          image: postgres:17.11-alpine
          imagePullPolicy: IfNotPresent
          command: ["sh", "-ec"]
          args:
            - |
              if [ "$BACKUP_FILE" = latest ]; then
                BACKUP_FILE="$(cat /restore/selected-backup)"
              fi
              (cd /restore && sha256sum -c "${BACKUP_FILE}.sha256")
              printf '%s' "$POSTGRES_PASSWORD" > /tmp/postgres-password
              chmod 600 /tmp/postgres-password
              initdb -D "$PGDATA" --username="$POSTGRES_USER" \
                --pwfile=/tmp/postgres-password \
                --auth-local=trust --auth-host=scram-sha-256 >/dev/null
              pg_ctl -D "$PGDATA" -o "-h 127.0.0.1 -k /tmp" -l /tmp/postgres.log start >/dev/null
              trap 'pg_ctl -D "$PGDATA" -m fast stop >/dev/null 2>&1 || true' EXIT
              until pg_isready -h 127.0.0.1 -U "$POSTGRES_USER" -d postgres; do sleep 1; done
              PGPASSWORD="$POSTGRES_PASSWORD" createdb \
                --host=127.0.0.1 --username="$POSTGRES_USER" "$POSTGRES_DB"
              PGPASSWORD="$POSTGRES_PASSWORD" pg_restore \
                --exit-on-error --no-owner --no-privileges \
                --host=127.0.0.1 --username="$POSTGRES_USER" \
                --dbname="$POSTGRES_DB" "/restore/$BACKUP_FILE"
              product_count="$(PGPASSWORD="$POSTGRES_PASSWORD" psql \
                --host=127.0.0.1 --username="$POSTGRES_USER" --dbname="$POSTGRES_DB" \
                --tuples-only --no-align --command='SELECT count(*) FROM products')"
              movement_count="$(PGPASSWORD="$POSTGRES_PASSWORD" psql \
                --host=127.0.0.1 --username="$POSTGRES_USER" --dbname="$POSTGRES_DB" \
                --tuples-only --no-align --command='SELECT count(*) FROM stock_movements')"
              migration_count="$(PGPASSWORD="$POSTGRES_PASSWORD" psql \
                --host=127.0.0.1 --username="$POSTGRES_USER" --dbname="$POSTGRES_DB" \
                --tuples-only --no-align --command="SELECT count(*) FROM schema_migrations WHERE version = '002-stock-movements.sql'")"
              [ "$migration_count" = 1 ] || { echo "Restored schema migration is missing" >&2; exit 1; }
              echo "Remote restore verified from ${BACKUP_FILE}: products=${product_count}, stock_movements=${movement_count}, schema_migration=present"
          env:
            - name: BACKUP_FILE
              value: __BACKUP_FILE__
            - name: POSTGRES_USER
              value: stockuser
            - name: POSTGRES_DB
              value: stockdb_remote_restore_test
            - name: POSTGRES_PASSWORD
              valueFrom:
                secretKeyRef:
                  name: __POSTGRES_SECRET_NAME__
                  key: __POSTGRES_SECRET_KEY__
            - name: PGDATA
              value: /var/lib/postgresql/data/pgdata
          securityContext:
            allowPrivilegeEscalation: false
            readOnlyRootFilesystem: true
            capabilities:
              drop: [ALL]
          resources:
            requests:
              cpu: 100m
              memory: 128Mi
            limits:
              cpu: 500m
              memory: 512Mi
          volumeMounts:
            - name: restore
              mountPath: /restore
              readOnly: true
            - name: data
              mountPath: /var/lib/postgresql/data
            - name: runtime
              mountPath: /var/run/postgresql
            - name: tmp
              mountPath: /tmp
      volumes:
        - name: restore
          emptyDir: {}
        - name: data
          emptyDir: {}
        - name: runtime
          emptyDir: {}
        - name: tmp
          emptyDir: {}
