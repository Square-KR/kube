# CloudFront 보존 설정 관리

2026-12-30에 검증한 [배포 두 개의 캐시와 WAF 설정](../incidents/2026-12-30-cloudfront-policy.md)은 Bunny 전환 전 기록이다. 공개 원본 폐기 후 복구 절차는 미검증이다.

## 목적과 범위

[이전 CloudFront 구성](../cloudfront-migration.md)의 배포, 함수, 웹 ACL과 관리 권한을 유지한다. 서비스 등록과 운영 DNS 변경에는 [Bunny 서비스 전환](../../charts/bunny/README.md)을 따른다. 서비스 제거에는 [서비스 제거 런북](remove-service.md)을 따른다.

## 사전 조건

- [현재 구성](../../README.md#현재-구성)과 [배포별 호스트 목록](../cloudfront-migration.md#배포와-호스트)에서 변경 범위를 확인한다.
- 저장소 루트에서 작업한다. 클러스터 조회에는 `KUBECONFIG=~/.kube/oke-squarek8s`를 사용한다.

## 절차

### 정책 변경

[CloudFront Application](../../networking/cloudfront/application.yaml)과 [Bunny Application](../../networking/bunny/application.yaml)이 같은 `projects/<서비스>/prod/values.yaml`의 `cloudfront` 설정을 읽는다. 정책을 바꾸기 전에 두 차트에서 영향을 받는 호스트를 확인한다.

- 웹 캐시는 `/_next/static/*` 경로에서만 허용한다. API는 `security.profile`을 `api`로 지정하고 캐시를 끈다.
- Bunny 차트는 `security.wafProfile`에 `standard`만 허용한다. `security.blockedUserAgents`는 빈 배열로 유지한다.
- [CloudFront 공유 프로필](../../charts/cloudfront/values.yaml)을 바꾸면 해당 프로필을 사용하는 모든 AWS 배포에 영향을 준다.

### 검사와 동기화

`scripts/validate-manifests.sh`와 `scripts/check-invariants.sh`로 정책과 라우트를 대조한다. `python3 -B charts/bunny/tests/check.py`로 Bunny 렌더링 결과를 확인한다. [저장소 검사](../../AGENTS.md)를 통과한 뒤 PR을 병합한다. ArgoCD에서 `cloudfront`, `ack-wafv2`, `bunny`의 동기화 상태를 확인한다.

## 검증

```bash
kubectl -n argocd get applications cloudfront ack-wafv2
kubectl -n cloudfront get webacls.wafv2.services.k8s.aws,externalsecrets,jobs
kubectl -n cloudfront get jobs --sort-by=.metadata.creationTimestamp
```

AWS 별칭과 Git의 `hosts`가 배포별로 같은지 확인한다. 웹 ACL 두 개의 `Ready`와 `ACK.ResourceSynced`가 참인지 확인한다. ExternalSecret 두 개의 `Ready`도 확인한다. 최신 Job의 이름으로 `kubectl -n cloudfront logs job/<이름>`을 실행한다.

함수와 캐시를 동시에 바꾸면 CronJob이 함수 테스트와 게시를 먼저 수행한다. 다음 실행에서 배포 상태가 `Deployed`이면 캐시 동작을 적용한다. 최종 로그에서 두 배포 모두 `function change False cache change False`인지 확인한다.

공개 호스트의 응답은 Bunny를 거친다. 공유 정책을 바꾸면 [Bunny 검증](../../charts/bunny/README.md)도 수행한다.

## 롤백

정책 변경을 Git에서 되돌린 뒤 검증 절차를 반복한다. CronJob을 삭제해도 이전 AWS 설정으로 돌아가지 않는다.

공개 원본을 폐기한 뒤에는 CNAME만 CloudFront로 되돌리면 원본 요청이 실패한다. CloudFront를 다시 사용하려면 별도 원본을 먼저 마련한다. 해제한 IP를 재사용하거나 현재 Bunny 원본 IP를 DNS에 공개하지 않는다. 새 원본의 접근 대역, TLS 인증서, 배포별 인증 키와 서비스 응답을 검증하기 전에는 공개 DNS를 유지한다.

## 문제 해결

- `unexpected aliases` 오류가 나면 AWS 배포의 전체 별칭을 같은 배포의 `hosts`와 대조한다. 진행 중인 등록이나 제거가 없으면 불일치 원인을 확인한 뒤 둘을 맞춘다.
- `shared ACL profiles must match` 오류가 나면 배포를 공유하는 프로젝트의 `wafProfile`을 비교한다.
- `unpublished function changes` 오류가 나면 AWS에 게시하지 않은 함수 초안과 Git의 정책을 비교한다. 초안의 처리 방법을 결정한 뒤 다시 동기화한다.
- `AccessDenied` 오류가 나면 OKE NAT의 출발지 주소와 IAM 정책을 확인한다.

### 관리 권한과 원본 대역

- NAT 교체는 미검증이다. 공인 IP가 바뀌면 `uv run --no-project --with boto3 --with pyyaml scripts/cloudfront-access.py --nat <새주소> --write`로 [권한 범위](../../scripts/cloudfront-access.py)를 확인한다. 반영할 때는 `--apply`를 추가한다. `--write`를 빼고 적용하면 두 IAM 사용자의 권한이 읽기 전용으로 바뀐다.
- IAM 키 교체는 미검증이다. 서울 리전 SSM의 `/infrastructure/cloudfront/controllers/` 아래 해당 SecureString을 새 키로 갱신한다. ExternalSecret 갱신과 ACK 재시작 후 동기화를 확인하고 이전 키를 폐기한다.

CloudFront 전용 원본을 별도로 준비할 때만 다음 두 항목을 수행한다.

- 원본 인증 키 교체는 미검증이다. 먼저 해당 배포의 ExternalSecret이 주기적으로 갱신되는지 확인한다. 해당 배포의 SSM 경로에 새 키를 `origin-key-next`로 저장한다. ExternalSecret의 `primary`는 유지한다. 같은 배포의 `origin-key-next`를 `next`로 추가한다. Envoy가 두 키를 허용하는지 확인한다. CloudFront의 원본 헤더를 교체한다. 배포 전파를 확인한 뒤 `origin-key`를 새 키로 갱신한다. `primary` 갱신을 확인한 뒤 `next`와 임시 SSM 파라미터를 제거한다.
- [AWS 원본 대역](https://ip-ranges.amazonaws.com/ip-ranges.json)이 바뀌면 `python3 scripts/cloudfront-prefixes.py`의 결과와 `terraform/cloudfront-origin-ipv4.json`을 비교한다. 추가 대역을 먼저 반영한다. 새 경로를 검증한 뒤 폐기 대역을 제거한다. 각 단계에서 기존 Object Storage state로 Terraform plan을 확인한 뒤 apply한다.

## 관련 문서

- [CloudFront 구성](../cloudfront-migration.md)
- [새 클러스터 구축](new-cluster.md)
