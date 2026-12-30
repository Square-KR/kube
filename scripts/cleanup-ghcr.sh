#!/usr/bin/env bash
set -euo pipefail

ORG="${ORG:-Square-KR}"
KEEP="${KEEP:-5}"
DRY_RUN="${DRY_RUN:-true}"
PACKAGE_TYPE="container"

if ! [[ "$KEEP" =~ ^[0-9]+$ ]] || (( KEEP < 1 )); then
  echo "KEEP must be a positive integer: ${KEEP}" >&2
  exit 1
fi

if [[ "$DRY_RUN" != "true" && "$DRY_RUN" != "false" ]]; then
  echo "DRY_RUN must be true or false: ${DRY_RUN}" >&2
  exit 1
fi

for cmd in gh jq helm yq; do
  command -v "$cmd" >/dev/null 2>&1 || { echo "$cmd is required" >&2; exit 1; }
done

chart="$(dirname "$0")/../charts/app"
registry="ghcr.io/$(tr '[:upper:]' '[:lower:]' <<<"$ORG")/"
images=()

# 한 환경이라도 렌더링에 실패하면 배포 태그가 빠질 수 있어 모든 환경을 확인한 뒤 정리를 시작한다.
shopt -s nullglob
for values_file in projects/*/*/values.yaml; do
  service="$(cut -d/ -f2 <<<"$values_file")"
  env="$(cut -d/ -f3 <<<"$values_file")"
  values_args=()
  [[ -f "projects/${service}/values.yaml" ]] && values_args+=(-f "projects/${service}/values.yaml")
  values_args+=(-f "$values_file")

  if ! image="$(
    helm template "$service" "$chart" -n "$env" "${values_args[@]}" |
      yq -er 'select(.kind == "Rollout") | .spec.template.spec.containers[] | select(.name == "app") | .image'
  )" || [[ ! "$image" =~ ^[^[:space:]@]+:[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}$ ]]; then
    echo "Expected one tagged Rollout app image for ${values_file}" >&2
    exit 1
  fi
  repository="$(tr '[:upper:]' '[:lower:]' <<<"${image%:*}")"
  [[ "$repository" == "$registry"* ]] || continue
  package="${repository#"$registry"}"
  if [[ ! "$package" =~ ^[a-z0-9]+(([._-]+|/)[a-z0-9]+)*$ ]]; then
    echo "Invalid GHCR package for ${values_file}" >&2
    exit 1
  fi
  images+=("$package:${image##*:}")
done

if (( ${#images[@]} == 0 )); then
  echo "No deployed GHCR packages found for ${ORG}" >&2
  exit 1
fi

deployed="$(printf '%s\n' "${images[@]}" | jq -Rn '
  reduce (inputs | split(":")) as [$package, $tag] ({}; .[$package] += [$tag])
')"

jq -r 'keys[]' <<<"$deployed" | while IFS= read -r package; do
  protected="$(jq -c --arg package "$package" '(.[$package] + ["latest"]) | unique' <<<"$deployed")"
  echo "Checking ${package} protected_tags=${protected}"
  versions_url="/orgs/${ORG}/packages/${PACKAGE_TYPE}/${package//\//%2F}/versions"

  versions_error_file="$(mktemp)"
  if ! versions_json="$(gh api --paginate --slurp "${versions_url}?per_page=100" 2>"$versions_error_file")"; then
    cat "$versions_error_file" >&2
    rm -f "$versions_error_file"
    echo "::error::Cannot access GHCR package ${ORG}/${package}. Grant this workflow repository Admin access in Package settings > Manage Actions access." >&2
    exit 1
  fi
  rm -f "$versions_error_file"

  deletable_json="$(
    jq --argjson protected "$protected" --argjson keep "$KEEP" '
      add
      # 태그 없는 버전은 multi-arch 이미지의 플랫폼별 child manifest일 수 있어 삭제하지 않는다.
      | map(select((.metadata.container.tags // []) | length > 0))
      | sort_by(.created_at) | reverse
      | to_entries
      | map(.value + {rank: (.key + 1)})
      | map(select(
          .rank > $keep
          and ((.metadata.container.tags // []) as $tags
            | all($protected[]; . as $protected_tag | ($tags | index($protected_tag) | not)))
        ))
    ' <<<"$versions_json"
  )"

  delete_count="$(jq 'length' <<<"$deletable_json")"

  if [[ "$delete_count" == "0" ]]; then
    echo "No old versions to delete for ${package}"
    continue
  fi

  jq -r '.[] | [.id, .created_at, ((.metadata.container.tags // []) | join(","))] | @tsv' <<<"$deletable_json" |
    while IFS=$'\t' read -r version_id created_at tags; do
      if [[ "$DRY_RUN" == "true" ]]; then
        echo "Would delete ${package} version=${version_id} created_at=${created_at} tags=${tags}"
      else
        echo "Deleting ${package} version=${version_id} created_at=${created_at} tags=${tags}"
        gh api --method DELETE "${versions_url}/${version_id}"
      fi
    done
done
