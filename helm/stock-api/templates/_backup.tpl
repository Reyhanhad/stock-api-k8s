{{- define "stock-api.backup.dumpContainer" -}}
- name: pg-dump
  image: "{{ .Values.backup.image.repository }}:{{ .Values.backup.image.tag }}"
  imagePullPolicy: {{ .Values.backup.image.pullPolicy }}
  command: ["sh", "-ec"]
  args:
    - |
      stamp="$(date -u +%Y%m%dT%H%M%SZ)"
      file="/backups/stockdb-${stamp}.dump"
      PGPASSWORD="$POSTGRES_PASSWORD" pg_dump \
        --host="$DB_HOST" \
        --port="$DB_PORT" \
        --username="$POSTGRES_USER" \
        --dbname="$POSTGRES_DB" \
        --format=custom \
        --no-owner \
        --no-privileges \
        --file="$file"
      pg_restore --list "$file" >/dev/null
      sha256sum "$file" > "${file}.sha256"
      find /backups -type f -name 'stockdb-*.dump*' -mtime "+${RETENTION_DAYS}" -delete
      if [ -n "${TRANSFER_DIR:-}" ]; then
        printf '%s\n' "${file##*/}" > "$TRANSFER_DIR/latest"
      fi
      echo "Backup verified: ${file##*/}"
  env:
    - name: DB_HOST
      value: {{ required "database.host is required when backup.enabled is true" .Values.database.host | quote }}
    - name: DB_PORT
      value: {{ .Values.database.port | quote }}
    - name: POSTGRES_USER
      value: {{ .Values.postgresql.auth.username | quote }}
    - name: POSTGRES_DB
      value: {{ .Values.postgresql.auth.database | quote }}
    - name: RETENTION_DAYS
      value: {{ .Values.backup.retentionDays | quote }}
    - name: TRANSFER_DIR
      value: {{ if .Values.backup.remote.enabled }}"/transfer"{{ else }}""{{ end }}
    - name: POSTGRES_PASSWORD
      valueFrom:
        secretKeyRef:
          name: {{ .Values.postgresql.auth.existingSecret }}
          key: {{ .Values.postgresql.auth.secretKey }}
  securityContext:
    allowPrivilegeEscalation: false
    readOnlyRootFilesystem: true
    capabilities:
      drop: [ALL]
  resources:
    {{- toYaml .Values.backup.resources | nindent 4 }}
  volumeMounts:
    - name: backups
      mountPath: /backups
    - name: tmp
      mountPath: /tmp
    {{- if .Values.backup.remote.enabled }}
    - name: transfer
      mountPath: /transfer
    {{- end }}
{{- end -}}
