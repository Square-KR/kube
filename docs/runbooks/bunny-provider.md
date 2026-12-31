# Bunny CDN 공급자 설치

새 클러스터에서 공급자를 다시 설치하고 기존 외부 리소스를 복구하는 절차는 미검증이다.

## 목적과 범위

Crossplane에 Bunny 공급자 두 개를 설치하고 리비전을 승인한다. 서비스별 Pull Zone과 호스트 등록은 [Bunny CDN 서비스 전환](bunny.md)을 따른다.

## 사전 조건

- 기존 GHCR 인증 정보와 AWS SSM에 `SecureString`을 등록할 권한이 필요하다.
- `kubectl`로 Crossplane 리소스와 `crossplane-system`, `bunny` 네임스페이스의 상태를 조회할 수 있어야 한다.
- ArgoCD의 `system` 앱은 [`crossplane` 앱](../../system/crossplane/application.yaml)을 먼저 등록하고 [`bunny-platform` 앱](../../system/bunny-platform/application.yaml)을 등록한다. 공급자 앱은 `enabled`를 `true`로 지정해 공급자 두 개와 공용 `DeploymentRuntimeConfig`를 설치한다.

ArgoCD가 `crossplane-system`에 `square-kr.io/ghcr-pull-secret: "true"` 라벨을 붙인다.
External Secrets Operator는 [기존 `ClusterExternalSecret`](../../system/external-secrets/ghcr-pull-secret.yaml)에 따라 이 네임스페이스에 `ghcr-pull-secret`을 만든다.
두 공급자는 `spec.packagePullSecrets`로 이 시크릿을 참조해 GHCR의 비공개 패키지와 런타임 이미지를 받는다.

## 절차

### 활성화 순서

각 단계의 Git 변경을 ArgoCD가 동기화한 뒤 결과를 확인한다.
상위 `Application`의 동기화가 끝나도 하위 컨트롤러가 CRD를 등록하기까지 시간이 걸린다.

1. 기존 GHCR 인증 정보로 `ghcr.io/square-kr/provider-family-bunnynet`과 `ghcr.io/square-kr/provider-bunnynet-cdn`의 `packageVersion` 태그를 받을 수 있는지 확인한다. 두 패키지의 런타임이 `linux/arm64`를 지원하는지 확인한다.
2. `crossplane-system`의 Crossplane과 RBAC Manager의 준비 상태를 확인한다. `providers.pkg.crossplane.io`와 `deploymentruntimeconfigs.pkg.crossplane.io`의 `Established` 조건을 확인한다.
3. `kubectl -n crossplane-system get externalsecret ghcr-pull-secret`으로 `Ready` 조건이 `True`인지 확인한다. `kubectl get providerrevisions.pkg.crossplane.io`로 두 리비전을 확인한다.
4. `revisionActivationPolicy`가 `Manual`이므로 최초 설치에도 승인이 필요하다. 각 `Provider`의 `status.currentRevision`과 패키지 출처를 검토한다. `system/bunny-platform/application.yaml`의 `helm.valuesObject.approvedRevisions`에 공급자 이름을 키로 추가한다. `name`에는 실제 리비전 이름을, `version`에는 검토한 `packageVersion`을 적는다. ArgoCD는 Crossplane이 만든 리비전의 `spec.desiredState`만 `Active`로 설정한다. `provider-family-bunnynet`을 먼저 승인하고 검증한 뒤 별도 변경으로 `provider-bunnynet-cdn`을 추가한다. 각 공급자를 활성화할 때마다 다음 조건을 모두 확인한 뒤 다음 단계로 넘어간다.
   - 승인한 `ProviderRevision`의 `spec.desiredState`가 `Active`다.
   - `Provider`의 `Healthy` 조건과 해당 리비전의 `Deployment`의 `Available` 조건이 모두 `True`다.
   - 해당 CRD의 `Established` 조건이 `True`다. Family는 `providerconfigs.upjet-bunnynet.m.upbound.io`, CDN은 `pullzones.cdn.upjet-bunnynet.m.upbound.io`를 확인한다.
5. AWS SSM의 `/infrastructure/bunny/controllers/cdn`에 문자열 필드 `api_key`를 담은 JSON 객체를 `SecureString`으로 등록한다. `aws-ssm`이 이 경로를 읽을 수 있는지 확인한다. `credentialsEnabled`를 `true`로 바꾼다. `kubectl -n bunny get externalsecret bunny-cdn`으로 `Ready` 조건을 확인한다.
6. CDN 리소스는 같은 네임스페이스에서 `providerConfigRef.kind`를 `ProviderConfig`로, `providerConfigRef.name`을 `bunny`로 지정한다.

### 버전 변경

패키지 버전을 바꾸면 Crossplane이 기존 리비전을 비활성화한다. 새 리비전을 승인할 때까지 컨트롤러의 설정 동기화가 멈춘다.

1. [활성화 순서](#활성화-순서) 1단계에서 새 패키지 두 개를 확인한다.
2. 이전 리비전의 활성화 설정을 Git에서 제거한다. 같은 변경에서 두 패키지의 `packageVersion`을 함께 바꾼다.
3. ArgoCD 동기화 후 [활성화 순서](#활성화-순서) 2단계부터 점검한다. 4단계에서 새 리비전을 순서대로 승인한다.

## 검증

`kubectl get providerrevisions.pkg.crossplane.io`로 두 공급자의 활성 리비전을 확인한다. [활성화 순서](#활성화-순서) 4단계의 공급자, 배포, CRD 조건을 모두 확인한다. `kubectl -n bunny get externalsecret bunny-cdn`으로 `Ready`가 `True`인지 확인한다.

## 롤백

공급자 버전 롤백은 미검증이다. [버전 변경](#버전-변경) 절차에 따라 현재 리비전의 승인 설정을 제거하고 두 패키지를 이전 버전으로 함께 되돌린다. 각 공급자의 현재 리비전을 확인한 뒤 [활성화 순서](#활성화-순서)에 따라 Family부터 다시 승인한다.

두 ArgoCD 앱은 `prune: false`이므로 플래그를 꺼도 기존 리소스는 남는다.
앱을 삭제할 때 기존 리소스를 유지하려면 연쇄 삭제를 끈다. 연쇄 삭제를 켜면 ArgoCD가 하위 리소스도 삭제할 수 있다.

## 관련 문서

- [Bunny 공급자 차트 입력값과 로컬 검증](../../charts/bunny-platform/README.md)
- [새 클러스터 구축](new-cluster.md)
