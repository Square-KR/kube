# Bunny CDN 공급자 차트

Crossplane의 Bunny 공급자와 공용 `DeploymentRuntimeConfig`를 렌더링한다. Pull Zone과 호스트는 [Bunny CDN 차트](../bunny/README.md)가 관리한다. 설치와 리비전 승인, 복구는 [Bunny CDN 공급자 설치](../../docs/runbooks/bunny-provider.md)를 따른다.

## 입력값

[공급자 Application](../../system/bunny-platform/application.yaml)의 `spec.source.helm.valuesObject`에서 [차트 기본값](values.yaml)을 덮어쓴다.

| 입력 | 내용 |
|---|---|
| `enabled` | 기본값은 `false`다. 켜면 Family와 CDN 공급자, 공용 런타임 설정을 만든다 |
| `credentialsEnabled` | 기본값은 `false`다. `enabled`와 함께 켜면 `bunny` 네임스페이스에 `ExternalSecret`과 `ProviderConfig`를 만든다 |
| `packageVersion` | 두 공급자에 공통으로 쓰는 패키지 태그다 |
| `approvedRevisions` | 기본값은 빈 맵이다. 공급자 이름을 키로 사용한다. `name`은 실제 리비전 이름이고 `version`은 `packageVersion`과 일치해야 한다 |

## 로컬 검증

저장소 루트에서 기본 렌더링이 비어 있는지 확인한다.
활성화한 출력에서 패키지 주소와 `ProviderConfig`의 네임스페이스를 확인한다.

```bash
helm lint charts/bunny-platform
helm template bunny-platform charts/bunny-platform -n bunny
helm template bunny-platform charts/bunny-platform -n bunny --set enabled=true
helm template bunny-platform charts/bunny-platform -n bunny --set enabled=true,credentialsEnabled=true
```
