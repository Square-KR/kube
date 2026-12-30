# Bunny CDN 공급자 설치

ArgoCD의 `system` 앱은 `crossplane` 앱을 먼저 등록하고 `bunny-platform` 앱을 등록한다.
`system/bunny-platform/application.yaml`은 `enabled`를 `true`로 지정해 공급자 두 개와 공용 `DeploymentRuntimeConfig`를 설치한다.
공급자 리비전은 수동으로 활성화한다. 기본값은 `credentialsEnabled: false`다.
`credentialsEnabled`도 켜면 `bunny` 네임스페이스에 `ExternalSecret`과 `ProviderConfig`를 만든다.
이 차트는 Bunny CDN의 Pull Zone이나 호스트 이름을 관리하지 않는다.

ArgoCD가 `crossplane-system`에 `square-kr.io/ghcr-pull-secret: "true"` 라벨을 붙인다.
External Secrets Operator는 [기존 `ClusterExternalSecret`](../../system/external-secrets/ghcr-pull-secret.yaml)에 따라 이 네임스페이스에 `ghcr-pull-secret`을 만든다.
두 공급자는 `spec.packagePullSecrets`로 이 시크릿을 참조해 GHCR의 비공개 패키지와 런타임 이미지를 받는다.

## 활성화 순서

각 단계의 Git 변경을 ArgoCD가 동기화한 뒤 결과를 확인한다.
상위 `Application`의 동기화가 끝나도 하위 컨트롤러가 CRD를 등록하기까지 시간이 걸린다.

1. 기존 GHCR 인증 정보로 `ghcr.io/square-kr/provider-family-bunnynet`과 `ghcr.io/square-kr/provider-bunnynet-cdn`의 `packageVersion` 태그를 받을 수 있는지 확인한다. 두 패키지의 런타임이 `linux/arm64`를 지원하는지 확인한다.
2. `crossplane-system`의 Crossplane과 RBAC Manager가 준비됐는지 확인한다. `providers.pkg.crossplane.io`와 `deploymentruntimeconfigs.pkg.crossplane.io`의 `Established` 조건을 확인한다.
3. `kubectl -n crossplane-system get externalsecret ghcr-pull-secret`으로 `Ready` 조건이 `True`인지 확인한다. `kubectl get providerrevisions.pkg.crossplane.io`로 두 리비전을 확인한다.
4. `revisionActivationPolicy`가 `Manual`이므로 최초 설치에도 승인이 필요하다. 각 `Provider`의 `status.currentRevision`과 패키지 출처를 검토한다. `system/bunny-platform/application.yaml`의 `helm.valuesObject.approvedRevisions`에 공급자 이름을 키로 추가한다. `name`에는 실제 리비전 이름을, `version`에는 검토한 `packageVersion`을 적는다. ArgoCD는 Crossplane이 만든 리비전의 `spec.desiredState`만 `Active`로 설정한다. `provider-family-bunnynet`을 먼저 승인하고 검증한 뒤 별도 변경으로 `provider-bunnynet-cdn`을 추가한다. 각 공급자를 활성화할 때마다 다음 조건을 모두 확인한 뒤 다음 단계로 넘어간다.
   - 승인한 `ProviderRevision`의 `spec.desiredState`가 `Active`다.
   - `Provider`의 `Healthy` 조건과 해당 리비전의 `Deployment`의 `Available` 조건이 모두 `True`다.
   - 해당 CRD의 `Established` 조건이 `True`다. Family는 `providerconfigs.upjet-bunnynet.m.upbound.io`, CDN은 `pullzones.cdn.upjet-bunnynet.m.upbound.io`를 확인한다.
5. AWS SSM의 `/infrastructure/bunny/controllers/cdn`에 문자열 필드 `api_key`를 담은 JSON 객체를 `SecureString`으로 등록한다. `aws-ssm`이 이 경로를 읽을 수 있는지 확인한다. `credentialsEnabled`를 `true`로 바꾼다. `kubectl -n bunny get externalsecret bunny-cdn`으로 `Ready` 조건을 확인한다.
6. CDN 리소스는 같은 네임스페이스에서 `providerConfigRef.kind`를 `ProviderConfig`로, `providerConfigRef.name`을 `bunny`로 지정한다.

버전을 올릴 때는 이전 리비전의 활성화 설정을 Git에서 제거하고 두 패키지의 `packageVersion`을 함께 바꾼다.
패키지 버전을 바꾸면 기존 리비전이 비활성화된다. 새 리비전을 4단계에서 승인할 때까지 컨트롤러의 설정 동기화가 멈춘다.
복구할 때는 두 패키지를 이전 버전으로 함께 되돌리고 현재 리비전을 확인한 뒤 같은 순서로 활성화한다.
두 ArgoCD 앱은 `prune: false`이므로 플래그를 꺼도 기존 리소스는 남는다.
앱을 삭제할 때 기존 리소스를 유지하려면 연쇄 삭제를 끈다. 연쇄 삭제를 켜면 ArgoCD가 하위 리소스도 삭제할 수 있다.

## 로컬 검증

저장소 루트에서 기본 렌더링이 비어 있는지 확인한다.
활성화한 출력에서 패키지 주소와 `ProviderConfig`의 네임스페이스를 확인한다.

```bash
helm lint charts/bunny-platform
helm template bunny-platform charts/bunny-platform -n bunny
helm template bunny-platform charts/bunny-platform -n bunny --set enabled=true
helm template bunny-platform charts/bunny-platform -n bunny --set enabled=true,credentialsEnabled=true
```
