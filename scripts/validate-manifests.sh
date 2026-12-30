#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

for cmd in helm kubeconform; do
  command -v "$cmd" >/dev/null 2>&1 || { echo "$cmd is required" >&2; exit 1; }
done

crd_schemas='https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json'
kubeconform_args=(-strict -summary -schema-location default -schema-location "$crd_schemas")

helm lint charts/app

for values_file in projects/*/*/values.yaml; do
  service="$(cut -d/ -f2 <<<"$values_file")"
  env="$(cut -d/ -f3 <<<"$values_file")"
  echo "Rendering ${values_file}"
  values_args=()
  [[ -f "projects/${service}/values.yaml" ]] && values_args+=(-f "projects/${service}/values.yaml")
  values_args+=(-f "$values_file")
  helm template "$service" charts/app -n "$env" "${values_args[@]}" | kubeconform "${kubeconform_args[@]}" -
done

find root.yaml system networking observability projects -name '*.yaml' ! -name values.yaml -print0 |
  xargs -0 kubeconform "${kubeconform_args[@]}"

# ACK WebACL은 공용 스키마 목록에 없어 컨트롤러와 같은 버전의 CRD로 검사한다.
edge_work="$(mktemp -d)"
trap 'rm -r "$edge_work"' EXIT
version="$(yq '.spec.source.targetRevision' networking/ack-wafv2/application.yaml)"
curl -fsSL --retry 2 "https://raw.githubusercontent.com/aws-controllers-k8s/wafv2-controller/v$version/config/crd/bases/wafv2.services.k8s.aws_webacls.yaml" \
  | yq -o=json '.spec.versions[] | select(.name=="v1alpha1") | .schema.openAPIV3Schema' > "$edge_work/webacl_v1alpha1.json"
args=()
while read -r key file; do
  args+=(--set-file "$key=charts/cloudfront/$file")
done < <(yq -r '.spec.source.helm.fileParameters[] | .name + " " + .path' networking/cloudfront/application.yaml)
helm lint charts/cloudfront "${args[@]}"
helm template cloudfront charts/cloudfront -n cloudfront "${args[@]}" > "$edge_work/rendered.yaml"
kubeconform -schema-location "$edge_work/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json" "${kubeconform_args[@]}" "$edge_work/rendered.yaml"
yq -r 'select(.kind=="ConfigMap").data."policies.json"' "$edge_work/rendered.yaml" | python3 -B scripts/test-cloudfront.py
