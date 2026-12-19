{{- define "app.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "app.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}

{{- define "app.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "app.labels" -}}
helm.sh/chart: {{ include "app.chart" . }}
{{ include "app.selectorLabels" . }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{- define "app.selectorLabels" -}}
app: {{ include "app.fullname" . }}
app.kubernetes.io/name: {{ include "app.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{- define "app.namespace" -}}
{{- .Release.Namespace }}
{{- end }}

{{- define "app.image" -}}
{{- $name := .Values.image.name | default (printf "%s/%s" .Values.image.registry (include "app.fullname" .)) -}}
{{- printf "%s:%s" $name (required "image.version is required" .Values.image.version) }}
{{- end }}

{{- define "app.secretPath" -}}
{{- .Values.externalSecret.path | default (printf "/%s/%s/" (include "app.namespace" .) (include "app.fullname" .)) }}
{{- end }}
