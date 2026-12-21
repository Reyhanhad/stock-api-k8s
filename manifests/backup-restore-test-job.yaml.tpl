apiVersion: batch/v1
kind: Job
metadata:
  name: __JOB_NAME__
  namespace: __NAMESPACE__
  labels:
    app.kubernetes.io/name: stock-api-backup-restore-test
    app.kubernetes.io/part-of: stock-api
spec:
  backoffLimit: 0
  activeDeadlineSeconds: 1800
  ttlSecondsAfterFinished: 3600
  template:
    metadata:
      labels:
        app.kubernetes.io/name: stock-api-backup-restore-test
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
      containers:
        - name: restore-test
          image: postgres:17.11-alpine
          imagePullPolicy: IfNotPresent
          command: ["sh", "-ec"]
          args:
            - |
              if [ "$BACKUP_FILE" = latest ]; then
                set -- /backups/stockdb-*.dump
                [ -f "$1" ] || { echo "No database backup found" >&2; exit 1; }
                BACKUP_FILE="${1##*/}"
              fi
              case "$BACKUP_FILE" in
                stockdb-*.dump) ;;
                *) echo "Invalid backup filename" >&2; exit 1 ;;
              esac
              (cd /backups && sha256sum -c "${BACKUP_FILE}.sha256")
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
                --dbname="$POSTGRES_DB" "/backups/$BACKUP_FILE"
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
              echo "Restore verified from ${BACKUP_FILE}: products=${product_count}, stock_movements=${movement_count}, schema_migration=present"
          env:
            - name: BACKUP_FILE
              value: __BACKUP_FILE__
            - name: POSTGRES_USER
              value: stockuser
            - name: POSTGRES_DB
              value: stockdb_restore_test
            - name: POSTGRES_PASSWORD
              valueFrom:
                secretKeyRef:
                  name: __SECRET_NAME__
                  key: __SECRET_KEY__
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
            - name: backups
              mountPath: /backups
              readOnly: true
            - name: data
              mountPath: /var/lib/postgresql/data
            - name: runtime
              mountPath: /var/run/postgresql
            - name: tmp
              mountPath: /tmp
      volumes:
        - name: backups
          persistentVolumeClaim:
            claimName: __BACKUP_PVC__
        - name: data
          emptyDir: {}
        - name: runtime
          emptyDir: {}
        - name: tmp
          emptyDir: {}
