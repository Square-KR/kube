{{- define "bunny.resource" -}}
---
apiVersion: cdn.upjet-bunnynet.m.upbound.io/v1alpha1
kind: {{ .kind }}
metadata:
  name: {{ .name }}
  namespace: {{ .namespace }}
  annotations:
    argocd.argoproj.io/sync-options: Prune=false,Delete=false
    argocd.argoproj.io/sync-wave: {{ .wave | quote }}
spec:
  managementPolicies: [Observe, Create, Update]
  providerConfigRef:
    kind: ProviderConfig
    name: bunny
  forProvider:
    {{- if ne .kind "Pullzone" }}
    pullzoneRef:
      name: {{ .zone }}
    {{- end }}
{{- end -}}
