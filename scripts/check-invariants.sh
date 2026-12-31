#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

for cmd in git helm yq python3; do
  command -v "$cmd" >/dev/null 2>&1 || { echo "$cmd is required" >&2; exit 1; }
done

failures=0
fail() {
  echo "FAIL $1: $2"
  failures=$((failures + 1))
}

expect() {
  local file="$1" expr="$2" want="$3" rule="$4" label="${5:-$1}" got
  got="$(yq "$expr" "$file")"
  [[ "$got" == "$want" ]] || fail "$label" "$rule (got: ${got//$'\n'/ })"
}

repo_url='https://github.com/Square-KR/kube'
canonical_include='{application.yaml,applicationset.yaml,**/application.yaml,**/applicationset.yaml}'
pinned_version='^v?[0-9]+\.[0-9]+\.[0-9]+$'
gateway=networking/gateway/gateway.yaml
appset=projects/applicationset.yaml
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

yaml_files=()
while IFS= read -r f; do
  if [[ -f "$f" ]]; then yaml_files+=("$f"); fi
done < <(git ls-files -co --exclude-standard -- '*.yaml' '*.yml' ':!charts/*/templates/*')

argo_files=()
for f in "${yaml_files[@]}"; do
  if grep -qxE 'Application|ApplicationSet' <<<"$(yq '.kind' "$f")"; then argo_files+=("$f"); fi
done

for f in */_application.yaml; do
  expect "$f" '.spec.source.directory.include' "$canonical_include" "include must be $canonical_include"
done

for f in "${argo_files[@]}"; do
  [[ "$f" =~ ^(root\.yaml|[^/]+/_application\.yaml|(.*/)?application\.yaml|(.*/)?applicationset\.yaml)$ ]] ||
    fail "$f" "Application(Set) files must be named root.yaml, <domain>/_application.yaml, application.yaml or applicationset.yaml"
  if [[ "$f" != root.yaml && ! -f "${f%%/*}/_application.yaml" ]]; then
    fail "$f" "Application(Set) must sit under a top-level directory with _application.yaml; root.yaml collects only */_application.yaml"
  fi
  if [[ "$f" == projects/* && "$f" != projects/_application.yaml && "$f" != "$appset" ]]; then
    fail "$f" "projects/ holds no Application(Set) besides _application.yaml and applicationset.yaml"
  fi
done

expect "$appset" '.spec.syncPolicy.preserveResourcesOnDeletion' true "spec.syncPolicy.preserveResourcesOnDeletion must be true"
expect "$appset" '.spec.template.metadata.finalizers // [] | length' 0 "spec.template.metadata.finalizers must be absent"
expect "$appset" '[.spec.template.spec.syncPolicy.syncOptions[] | select(. == "RespectIgnoreDifferences=true")] | length' 1 \
  "syncOptions must contain RespectIgnoreDifferences=true"
for pointer in /spec/selector/rollouts-pod-template-hash '/spec/template/metadata/annotations/reloader.stakater.com~1last-reloaded-from'; do
  expect "$appset" "[.spec.template.spec.ignoreDifferences[].jsonPointers[] | select(. == \"$pointer\")] | length" 1 \
    "ignoreDifferences must contain jsonPointer $pointer"
done

for f in $(git ls-files -co --exclude-standard | grep -E '(^|/)kustomization\.ya?ml$' || true); do
  if [[ -f "$f" ]]; then fail "$f" "kustomization.yaml is not used; services deploy through charts/app"; fi
done

for dir in projects/*/*/; do
  dir="${dir%/}"
  [[ "${dir##*/}" =~ ^(dev|prod)$ ]] || fail "$dir" "environment directory must be dev or prod"
done

listeners="$(yq 'select(.kind == "Gateway") | .spec.listeners[].name' "$gateway")"

for values_file in projects/*/*/values.yaml; do
  service="$(cut -d/ -f2 <<<"$values_file")"
  env="$(cut -d/ -f3 <<<"$values_file")"
  rendered="$work/$service-$env.yaml"
  values_args=()
  if [[ -f "projects/${service}/values.yaml" ]]; then values_args+=(-f "projects/${service}/values.yaml"); fi
  values_args+=(-f "$values_file")
  if ! helm template "$service" charts/app -n "$env" "${values_args[@]}" >"$rendered" 2>"$work/err"; then
    fail "$values_file" "helm template failed: $(grep -m1 Error "$work/err" || head -n1 "$work/err")"
    continue
  fi

  for f in "$rendered" "projects/$service/$env"/*.yaml; do
    if [[ "$f" == "$values_file" ]]; then continue; fi
    while IFS= read -r kind; do
      [[ "$kind" =~ ^(Rollout|Service|ExternalSecret|HTTPRoute|null|---)?$ ]] ||
        fail "$values_file" "service deploys only Rollout, Service, ExternalSecret, HTTPRoute (found $kind)"
    done < <(yq '.kind' "$f")
  done

  expect "$rendered" 'select(.kind == "Rollout") | .spec.selector.matchLabels | sort_keys(.) | to_json(0)' \
    "{\"app\":\"$service\",\"app.kubernetes.io/instance\":\"$service\",\"app.kubernetes.io/name\":\"app\"}" \
    "Rollout selector must be {app: $service, app.kubernetes.io/name: app, app.kubernetes.io/instance: $service}" "$values_file"

  expect "$rendered" 'select(.kind == "Rollout") | .spec.template.spec.imagePullSecrets | to_json(0)' '[{"name":"ghcr-pull-secret"}]' \
    "imagePullSecrets must be the shared ghcr-pull-secret only" "$values_file"

  while IFS=$'\t' read -r section hostnames; do
    if ! grep -qxF "$section" <<<"$listeners"; then
      fail "$values_file" "route.sectionName $section is not a listener in $gateway"
      continue
    fi
    listener_host="$(LISTENER="$section" yq 'select(.kind == "Gateway") | .spec.listeners[] | select(.name == strenv(LISTENER)) | .hostname // ""' "$gateway")"
    # 와일드카드 인증서는 한 단계 서브도메인만 덮는다. Gateway API는 여러 단계도 붙여 주지만 TLS가 실패한다.
    for host in $hostnames; do
      if [[ "$host" != "$listener_host" ]] &&
        ! [[ "$listener_host" == \*.* && "$host" == *."${listener_host#\*.}" && "${host%."${listener_host#\*.}"}" != *.* ]]; then
        fail "$values_file" "hostname $host does not match listener $section hostname '${listener_host}'"
      fi
    done
  done < <(yq -N 'select(.kind == "HTTPRoute") | .spec.parentRefs[0].sectionName + "\t" + (.spec.hostnames | join(" "))' "$rendered")
done

python3 scripts/check-bunny-routes.py "$work" || fail bunny "origin or project configuration mismatch"

reloader=system/reloader/application.yaml
expect "$reloader" '.spec.source.helm.valuesObject.reloader.syncAfterRestart' false "reloader.syncAfterRestart must be false"
expect "$reloader" '.spec.source.helm.valuesObject.reloader.reloadStrategy' annotations "reloader.reloadStrategy must be annotations"

envoy=networking/gateway/envoy.yaml
proxy='select(.kind == "EnvoyProxy") | .spec.provider.kubernetes'
expect "$envoy" "$proxy.envoyService.type" ClusterIP "Only envoy-bunny may provision the public Envoy load balancer"
expect "$envoy" "$proxy.envoyService | has(\"externalTrafficPolicy\")" false "ClusterIP must omit externalTrafficPolicy"
lb_annotations='^(oci[.]oraclecloud[.]com/|service[.]beta[.]kubernetes[.]io/oci-load-balancer-)'
expect "$envoy" "$proxy.envoyService.annotations // {} | keys | any_c(test(\"$lb_annotations\"))" false \
  "ClusterIP must omit OCI load balancer annotations"
expect "$envoy" "$proxy.envoyPDB.minAvailable >= 1" true "envoyPDB.minAvailable must be at least 1"
expect "$envoy" "$proxy | .envoyDeployment.pod.topologySpreadConstraints | map(select(.topologyKey == \"kubernetes.io/hostname\" and .whenUnsatisfiable == \"DoNotSchedule\")) | length > 0" true \
  "envoyDeployment needs a kubernetes.io/hostname topologySpreadConstraint with DoNotSchedule"

envoy_lb=networking/gateway/envoy-lb.yaml
expect "$envoy_lb" '.metadata.annotations."oci.oraclecloud.com/security-rule-management-mode"' None \
  "Envoy LB must not manage security rules"
expect "$envoy_lb" '.spec.type' LoadBalancer "Envoy LB must be a LoadBalancer"
expect "$envoy_lb" '.metadata.labels."app.kubernetes.io/managed-by" != "envoy-gateway"' true \
  "Envoy Gateway must not manage the public Envoy Service"
expect "$envoy_lb" '.spec.externalTrafficPolicy' Local "Envoy LB externalTrafficPolicy must be Local"
expect "$envoy_lb" '.spec.ports | sort_by(.port) | map([.port, .targetPort, .protocol // "TCP"]) | to_json(0)' \
  '[[80,10080,"TCP"],[443,10443,"TCP"],[9443,9443,"TCP"]]' "Envoy LB must expose only Cloudflare and Bunny ports"
nsg_annotation='.metadata.annotations."oci.oraclecloud.com/oci-network-security-groups"'
nsgs="$nsg_annotation | split(\",\")"
expect "$envoy_lb" "$nsgs | length" 5 "Envoy LB needs five NSGs"
expect "$envoy_lb" "$nsgs | unique | length" 5 "Envoy LB needs distinct NSGs"
expect "$envoy_lb" "$nsgs | all_c(test(\"^ocid1[.]networksecuritygroup[.]oc1[.]ap-seoul-1[.][a-z0-9]+$\"))" true \
  "Envoy LB needs valid OCI NSG IDs"
# CI에서는 Terraform state를 읽지 못하므로 원본 대역 갱신 시 출력값과 순서까지 대조한다.
if [[ -n ${BUNNY_LB_NSG_IDS+x} ]]; then
  expect "$envoy_lb" "$nsg_annotation == strenv(BUNNY_LB_NSG_IDS)" true "Envoy LB NSGs must match Terraform in order"
fi

datadog=observability/datadog/datadog-agent.yaml
expect "$datadog" 'select(.kind == "DatadogAgent") | .spec.override.nodeAgent.securityContext.seLinuxOptions.type' spc_t \
  "nodeAgent seLinuxOptions.type must be spc_t"

check_revision() {
  local file="$1" repo="$2" revision="$3"
  if [[ "$repo" == "$repo_url" ]]; then
    [[ "$revision" == HEAD ]] || fail "$file" "source $repo must use revision HEAD (got: $revision)"
  else
    [[ "$revision" =~ $pinned_version ]] || fail "$file" "source $repo must pin an exact version (got: $revision)"
  fi
}

for f in "${argo_files[@]}"; do
  while IFS=$'\t' read -r repo revision; do
    check_revision "$f" "$repo" "$revision"
  done < <(yq 'select(.kind == "Application" or .kind == "ApplicationSet") |
    ((.spec.source, .spec.sources[], .spec.template.spec.source, .spec.template.spec.sources[]) | select(. != null) | .repoURL + "\t" + (.targetRevision // "")),
    (.spec.generators[].git | select(. != null) | .repoURL + "\t" + (.revision // ""))' "$f")
done

helmfile=bootstrap/argocd/helmfile.yaml
while IFS=$'\t' read -r release version; do
  [[ "$version" =~ $pinned_version ]] || fail "$helmfile" "release $release must pin an exact version (got: $version)"
done < <(yq '.releases[] | .name + "\t" + (.version // "")' "$helmfile")

if ((failures > 0)); then
  echo "${failures} invariant violation(s)" >&2
  exit 1
fi
echo "All invariants hold"
