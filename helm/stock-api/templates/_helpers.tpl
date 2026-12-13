{{- define "stock-api.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "stock-api.fullname" -}}
{{- if .Values.fullnameOverride -}}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- $name := default .Chart.Name .Values.nameOverride -}}
{{- if contains $name .Release.Name -}}
{{- .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- define "stock-api.labels" -}}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" }}
app.kubernetes.io/name: {{ include "stock-api.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/part-of: stock-api
{{- end -}}

{{- define "stock-api.selectorLabels" -}}
app.kubernetes.io/name: {{ include "stock-api.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "stock-api.postgresName" -}}
{{- printf "%s-postgresql" (include "stock-api.fullname" .) | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "stock-api.postgresqlFullname" -}}
{{- include "stock-api.postgresName" . -}}
{{- end -}}

{{- define "stock-api.postgresqlSelectorLabels" -}}
app.kubernetes.io/name: {{ include "stock-api.postgresqlFullname" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}
