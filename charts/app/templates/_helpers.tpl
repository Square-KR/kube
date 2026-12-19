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

{{- /* 바꾸면 기존 ReplicaSet, Service 셀렉터와 어긋나 모든 서비스를 다시 배포해야 한다. */ -}}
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
