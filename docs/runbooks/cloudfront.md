# CloudFront 정책 변경과 복구

마지막 검증일은 2026-12-30이다. 검증 범위는 [운영 배포 두 개의 캐시와 WAF 설정](../incidents/2026-12-30-cloudfront-policy.md)이다. 장애 시 DNS 복구, NAT 교체와 키 교체는 미검증이다.

## 목적과 범위

기존 배포에 연결된 [프로젝트별 설정](../cloudfront-migration.md#프로젝트별-설정)을 변경하고 AWS 반영 결과를 확인한다. 배포와 구독은 유지한다.

## 사전 조건

- [현재 구성](../../README.md#현재-구성)과 [배포별 호스트 목록](../cloudfront-migration.md#배포와-호스트)에서 변경 범위를 확인한다.
- 저장소 루트에서 작업한다. 클러스터 조회에는 `KUBECONFIG=~/.kube/oke-squarek8s`를 사용한다.

## 절차

### 1. 정책 변경

`projects/<서비스>/prod/values.yaml`의 `cloudfront`를 수정한다. 웹의 정적 파일 캐시를 켜는 예시다.

```yaml
cloudfront:
  cache:
    enabled: true
    paths:
      - /_next/static/*
  security:
    profile: web
    wafProfile: standard
    blockedUserAgents: []
```

- 캐시를 끄려면 `cache.enabled`를 `false`로 설정한다. API는 `security.profile`을 `api`로 두고 캐시를 끈다.
- 특정 호스트에서만 User-Agent를 차단하려면 `blockedUserAgents`에 문자열을 추가한다. 각 항목에는 영문자, 숫자와 `._/-`만 사용하고 길이는 3자에서 64자로 제한한다.
- 웹 ACL을 바꾸려면 같은 배포에 속한 모든 프로젝트의 `wafProfile`을 함께 수정한다. `strict`를 적용하기 전에 오탐과 본문 크기 제한을 점검한다. [공유 프로필](../../charts/cloudfront/values.yaml)을 직접 고치면 해당 프로필을 사용하는 모든 배포에 영향을 준다.

### 2. 검사와 동기화

`scripts/validate-manifests.sh`로 렌더링과 정책 검사를 실행한다. [저장소 검사](../../AGENTS.md)를 통과한 변경을 PR로 병합한다. ArgoCD에서 `cloudfront`와 `ack-wafv2`가 모두 `Synced`, `Healthy`인지 확인한다.

## 검증

```bash
kubectl -n argocd get applications cloudfront ack-wafv2
kubectl -n cloudfront get webacls.wafv2.services.k8s.aws,externalsecrets,jobs
kubectl -n cloudfront get jobs --sort-by=.metadata.creationTimestamp
```

웹 ACL 두 개의 `Ready`와 `ACK.ResourceSynced`가 참인지 확인한다. ExternalSecret 두 개의 `Ready`도 확인한다. 최신 Job의 이름으로 `kubectl -n cloudfront logs job/<이름>`을 실행한다.

함수와 캐시를 동시에 바꾸면 CronJob이 함수 테스트와 게시를 먼저 수행한다. 다음 실행에서 배포 상태가 `Deployed`이면 캐시 동작을 적용한다. 최종 로그에서 두 배포 모두 `function change False cache change False`인지 확인한다.

- 캐시를 켠 웹의 실제 `/_next/static/` 파일을 같은 엣지에서 두 번 요청한다. 두 번째 응답의 `X-Cache`가 `Hit from cloudfront`인지 확인한다. 같은 경로를 API 호스트로 요청하면 404여야 한다.
- HTML, API와 세션 조회를 반복한다. 응답이 캐시에 적중하지 않는지 확인한다. 로그인과 업로드는 테스트 계정으로, 결제 알림은 샌드박스로 검증한다.

## 롤백

정책 변경을 Git에서 되돌린 뒤 검증 절차를 반복한다. CronJob을 삭제해도 이전 AWS 설정으로 돌아가지 않는다.

DNS 복구는 미검증이다. 인증 우회, 세션 혼입, 정상 웹훅 서명 검증 실패가 발생하거나 외부 검사가 3회 연속 실패하면 해당 호스트의 기존 443 라우트부터 확인한다. 해당 호스트만 LB 공인 IP를 가리키는 Cloudflare 프록시 A 레코드로 되돌린다. MX와 TXT는 유지한다. DNS 캐시가 만료될 때까지 두 경로를 유지한다. 다른 호스트가 공유하는 배포는 삭제하지 않는다.

## 문제 해결

- `shared ACL profiles must match` 오류가 나면 배포를 공유하는 프로젝트의 `wafProfile`을 비교한다.
- `unpublished function changes` 오류가 나면 AWS에 게시하지 않은 함수 초안과 Git의 정책을 비교한다. 초안의 처리 방법을 결정한 뒤 다시 동기화한다.
- `AccessDenied` 오류가 나면 OKE NAT의 출발지 주소와 IAM 정책을 확인한다.

### 관리 권한과 원본 대역

- NAT 교체는 미검증이다. 공인 IP가 바뀌면 `uv run --no-project --with boto3 --with pyyaml scripts/cloudfront-access.py --nat <새주소> --write`로 [권한 범위](../../scripts/cloudfront-access.py)를 확인한다. 반영할 때는 `--apply`를 추가한다. `--write`를 빼고 적용하면 두 IAM 사용자의 권한이 읽기 전용으로 바뀐다.
- IAM 키 교체는 미검증이다. 서울 리전 SSM의 `/infrastructure/cloudfront/controllers/` 아래 해당 SecureString을 새 키로 갱신한다. ExternalSecret 갱신과 ACK 재시작 후 동기화를 확인하고 이전 키를 폐기한다.
- 원본 인증 키 교체는 미검증이다. Envoy에 새 키와 기존 키를 함께 허용한다. CloudFront의 원본 헤더를 교체하고 배포 전파를 확인한 뒤 이전 키를 제거한다.
- [AWS 원본 대역](https://ip-ranges.amazonaws.com/ip-ranges.json)이 바뀌면 `python3 scripts/cloudfront-prefixes.py`의 결과와 `terraform/cloudfront-origin-ipv4.json`을 비교한다. 추가 대역을 먼저 반영한다. 새 경로를 검증한 뒤 폐기 대역을 제거한다. 각 단계에서 기존 Object Storage state로 Terraform plan을 확인한 뒤 apply한다.

## 관련 문서

- [CloudFront 구성](../cloudfront-migration.md)
- [새 클러스터 구축](new-cluster.md)
