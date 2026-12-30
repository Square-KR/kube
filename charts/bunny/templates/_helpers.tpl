{{- define "bunny.resource" -}}
---
apiVersion: cdn.upjet-bunnynet.m.upbound.io/v1alpha1
kind: {{ .kind }}
metadata:
  name: {{ .name }}
  namespace: {{ .namespace }}
  annotations:
    argocd.argoproj.io/sync-options: Prune=false,Delete=false
spec:
  {{- if .attachOnly }}
  # TLS가 꺼진 상태에서 Update를 허용하면 공급자가 DNS 인증으로 발급한 인증서를 삭제한다.
  managementPolicies: [Observe, Create]
  {{- else }}
  managementPolicies: [Observe, Create, Update]
  {{- end }}
  providerConfigRef:
    kind: ProviderConfig
    name: bunny
  forProvider:
    {{- if ne .kind "Pullzone" }}
    pullzoneRef:
      name: {{ .zone }}
    {{- end }}
{{- end -}}
