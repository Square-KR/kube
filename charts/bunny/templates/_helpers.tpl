{{- define "bunny.resource" -}}
---
apiVersion: cdn.upjet-bunnynet.m.upbound.io/v1alpha1
kind: {{ .kind }}
metadata:
  name: {{ .name }}
  namespace: {{ .namespace }}
  annotations:
    argocd.argoproj.io/sync-options: Prune=false,Delete=false
    {{- if eq .kind "Shield" }}
    crossplane.io/external-name: {{ required "Shield requires pullzoneId" .pullzoneId | int64 | quote }}
    {{- end }}
spec:
  {{- if eq .kind "Shield" }}
  # Bunny가 자동 생성한 Basic Shield는 PATCH를 허용하지 않아 조회만 한다.
  managementPolicies: [Observe]
  {{- else if .attachOnly }}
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
